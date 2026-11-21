-- 19_voucher.sql
--
-- Voucher potongan harga untuk event berbayar.
--
-- Keputusan rancangan yang penting:
--
--   1. Voucher TIDAK mengubah `events.harga`. Trigger jaga_harga_event
--      (migrasi 11) menolak perubahan harga begitu ada pembayaran menunggu
--      atau lunas, dan memang harus begitu: harga yang sudah dibayar orang
--      tidak boleh berubah surut. Potongan hanya memotong nominal transaksi
--      saat tagihan dibuat, sehingga event yang sudah punya peserta berbayar
--      tetap bisa diberi voucher tanpa menyentuh data lama sama sekali.
--
--   2. Potongan dihitung di dalam siapkan_pembayaran, bukan dikirim browser.
--      Aturannya sama dengan nominal harga: yang boleh dipercaya hanya angka
--      yang dibaca sendiri dari basis data. Browser cuma mengirim kodenya.
--
--   3. Pemakaian voucher tidak disimpan sebagai penghitung. Jumlah terpakai
--      dihitung dari baris pembayaran yang memakai kode itu, sama seperti
--      jumlah peserta yang dihitung dari baris rsvps. Penghitung yang
--      disimpan bisa meleset kalau ada transaksi yang gagal di tengah jalan.
--
--   4. Voucher terikat pada satu event. Karena siapkan_pembayaran sudah
--      mengunci baris event, dua orang yang menukarkan kuota terakhir pada
--      detik yang sama otomatis diproses berurutan tanpa kunci tambahan.
--
--   5. Potongan tidak boleh membuat tagihan menjadi nol. Midtrans menolak
--      nominal nol, dan pendaftaran gratis punya jalurnya sendiri
--      (rsvp_event) yang sengaja menolak event berbayar. Sisa bayar minimal
--      sama dengan HARGA_MINIMAL di src/lib/pembayaran.ts, yaitu Rp 1.000.

-- ============================================================
-- 1. Tabel voucher
-- ============================================================

create table if not exists public.voucher (
  kode           text primary key check (kode ~ '^[A-Z0-9]{4,20}$'),
  event_id       uuid not null references public.events (id) on delete cascade,
  potongan       integer not null check (potongan >= 1000),
  -- Kosong berarti tanpa batas pemakaian.
  kuota          integer check (kuota is null or kuota > 0),
  -- Kosong berarti berlaku sampai pendaftaran event ditutup.
  berlaku_sampai timestamptz,
  aktif          boolean not null default true,
  dibuat_oleh    uuid references public.profiles (id) on delete set null,
  created_at     timestamptz not null default now()
);

create index if not exists voucher_event_idx on public.voucher (event_id, aktif);

alter table public.voucher enable row level security;

-- Hanya penyelenggara event itu dan admin yang boleh melihat serta mengelola
-- voucher. Peserta sengaja tidak diberi hak baca: kalau daftar kodenya bisa
-- dibaca, voucher kehilangan gunanya. Peserta memeriksa kode lewat fungsi
-- periksa_voucher di bawah, yang hanya menjawab satu kode per permintaan.
drop policy if exists "kelola voucher event sendiri" on public.voucher;
create policy "kelola voucher event sendiri" on public.voucher
  for all to authenticated
  using (public.is_admin() or public.is_organizer_of(event_id))
  with check (public.is_admin() or public.is_organizer_of(event_id));

-- ============================================================
-- 2. Potongan harus menyisakan tagihan yang sah
--
-- Diperiksa saat voucher dibuat atau disunting, bukan hanya saat ditukarkan,
-- supaya panitia langsung tahu angkanya kebesaran dan tidak menerbitkan kode
-- yang nanti gagal dipakai peserta.
-- ============================================================

create or replace function public.jaga_potongan_voucher()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_harga integer;
begin
  select harga into v_harga from public.events where id = new.event_id;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if v_harga <= 0 then
    raise exception 'Event ini gratis, jadi tidak memerlukan voucher';
  end if;
  if new.potongan > v_harga - 1000 then
    -- Pemisah ribuan ditulis manual seperti di konfirmasi_pembayaran: pemisah
    -- bawaan to_char mengikuti lc_numeric server, yang belum tentu titik.
    raise exception 'Potongan terlalu besar. Harga tiket Rp %, dan sisa bayar minimal Rp 1.000, jadi potongan paling banyak Rp %',
      replace(to_char(v_harga, 'FM999,999,999'), ',', '.'),
      replace(to_char(v_harga - 1000, 'FM999,999,999'), ',', '.');
  end if;
  return new;
end;
$$;

revoke all on function public.jaga_potongan_voucher() from public, anon, authenticated;

drop trigger if exists jaga_potongan_voucher on public.voucher;
create trigger jaga_potongan_voucher
  before insert or update of potongan, event_id on public.voucher
  for each row execute function public.jaga_potongan_voucher();

-- ============================================================
-- 3. Jejak voucher di tabel pembayaran
--
-- Sengaja tanpa foreign key ke voucher: kode disimpan sebagai catatan
-- riwayat, jadi tetap terbaca di laporan walaupun vouchernya kemudian
-- dihapus panitia. `jumlah` tetap berarti uang yang ditagih, sehingga
-- pemeriksaan nominal di konfirmasi_pembayaran dan penjumlahan pendapatan di
-- halaman Analitik ikut benar tanpa diubah.
-- ============================================================

alter table public.pembayaran add column if not exists kode_voucher text;
alter table public.pembayaran add column if not exists potongan integer not null default 0;
alter table public.pembayaran drop constraint if exists pembayaran_potongan_check;
alter table public.pembayaran add constraint pembayaran_potongan_check check (potongan >= 0);

create index if not exists pembayaran_voucher_idx
  on public.pembayaran (kode_voucher)
  where kode_voucher is not null;

-- ============================================================
-- 4. Berapa kali sebuah voucher sudah terpakai
--
-- Yang dihitung adalah transaksi menunggu dan lunas. Transaksi menunggu ikut
-- dihitung dengan alasan yang sama seperti kursi ditahan: selama tagihannya
-- masih berlaku, jatahnya belum boleh diberikan ke orang lain. Transaksi yang
-- gagal atau kedaluwarsa melepas jatahnya kembali dengan sendirinya.
-- ============================================================

create or replace function public.voucher_terpakai(p_kode text)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::int
    from public.pembayaran
   where kode_voucher = p_kode
     and status in ('menunggu', 'lunas');
$$;

revoke all on function public.voucher_terpakai(text) from public, anon;
grant execute on function public.voucher_terpakai(text) to authenticated, service_role;

-- ============================================================
-- 5. Memeriksa kode sebelum membayar
--
-- Dipanggil dari layar ringkasan pesanan supaya peserta melihat potongannya
-- sebelum jendela Midtrans terbuka. Tidak membuat tagihan dan tidak menahan
-- kursi, jadi aman dipanggil berkali-kali. Dibatasi 10 percobaan per menit
-- per akun, karena kode voucher bisa ditebak paksa.
--
-- Selalu mengembalikan jsonb, tidak pernah melempar galat untuk kode yang
-- salah: bagi peserta, kode keliru adalah keadaan biasa, bukan kerusakan.
-- ============================================================

create or replace function public.periksa_voucher(p_event_id uuid, p_kode text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event    public.events%rowtype;
  v_voucher  public.voucher%rowtype;
  v_kode     text := upper(btrim(coalesce(p_kode, '')));
  v_potongan integer;
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;
  perform public.batasi('voucher', auth.uid()::text, 10, 60);

  if v_kode = '' then
    return jsonb_build_object('sah', false, 'alasan', 'Masukkan kode vouchernya dulu.');
  end if;

  select * into v_event from public.events where id = p_event_id;
  if not found or v_event.status <> 'approved' then
    return jsonb_build_object('sah', false, 'alasan', 'Event tidak ditemukan.');
  end if;
  if v_event.harga <= 0 then
    return jsonb_build_object('sah', false, 'alasan', 'Event ini gratis, voucher tidak diperlukan.');
  end if;

  select * into v_voucher from public.voucher where kode = v_kode and event_id = p_event_id;
  if not found then
    return jsonb_build_object('sah', false, 'alasan', 'Kode voucher tidak berlaku untuk event ini.');
  end if;
  if not v_voucher.aktif then
    return jsonb_build_object('sah', false, 'alasan', 'Voucher ini sudah tidak berlaku.');
  end if;
  if v_voucher.berlaku_sampai is not null and now() > v_voucher.berlaku_sampai then
    return jsonb_build_object('sah', false, 'alasan', 'Masa berlaku voucher ini sudah lewat.');
  end if;
  if v_voucher.kuota is not null and public.voucher_terpakai(v_kode) >= v_voucher.kuota then
    return jsonb_build_object('sah', false, 'alasan', 'Kuota voucher ini sudah habis.');
  end if;
  if exists (select 1 from public.rsvps where event_id = p_event_id and user_id = auth.uid()) then
    return jsonb_build_object('sah', false, 'alasan', 'Anda sudah terdaftar di event ini.');
  end if;

  -- Dipotong lagi kalau harga event turun setelah vouchernya dibuat.
  v_potongan := least(v_voucher.potongan, v_event.harga - 1000);

  return jsonb_build_object(
    'sah', true,
    'kode', v_kode,
    'potongan', v_potongan,
    'totalBayar', v_event.harga - v_potongan
  );
end;
$$;

revoke all on function public.periksa_voucher(uuid, text) from public, anon;
grant execute on function public.periksa_voucher(uuid, text) to authenticated;

-- ============================================================
-- 6. siapkan_pembayaran menerima kode voucher
--
-- Sama dengan versi di migrasi 15, ditambah empat hal: parameter kode,
-- pencarian potongan, nominal yang sudah dipotong, dan kode yang ikut
-- tersimpan di baris pembayaran. Versi tiga parameter dibuang supaya
-- pemanggilan tanpa kode tidak menjadi ambigu.
-- ============================================================

drop function if exists public.siapkan_pembayaran(uuid, uuid, text);

create or replace function public.siapkan_pembayaran(
  p_event_id     uuid,
  p_user_id      uuid,
  p_order_id     text,
  p_kode_voucher text default null
)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event    public.events%rowtype;
  v_profil   public.profiles%rowtype;
  v_aktif    public.pembayaran%rowtype;
  v_voucher  public.voucher%rowtype;
  v_kode     text := nullif(upper(btrim(coalesce(p_kode_voucher, ''))), '');
  v_potongan integer := 0;
  v_terisi   integer;
  v_batas    timestamptz := now() + interval '15 minutes';
begin
  select * into v_event from public.events where id = p_event_id for update;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if v_event.status <> 'approved' then
    raise exception 'Event belum disetujui';
  end if;
  if v_event.harga <= 0 then
    raise exception 'Event ini gratis. Daftar lewat tombol Daftar';
  end if;
  if v_event.rsvp_deadline is not null and now() > v_event.rsvp_deadline then
    raise exception 'Pendaftaran untuk event ini sudah ditutup';
  end if;
  if now() > v_event.end_date then
    raise exception 'Event ini sudah selesai';
  end if;

  select * into v_profil from public.profiles where id = p_user_id;
  if not found then
    raise exception 'Lengkapi profil terlebih dahulu';
  end if;
  if v_profil.jenis_peserta = 'umum' then
    if not v_event.terbuka_umum then
      raise exception 'Event ini khusus mahasiswa UIR';
    end if;
    if coalesce(v_profil.asal_instansi, '') = '' then
      raise exception 'Lengkapi asal instansi di halaman Profil sebelum mendaftar';
    end if;
  end if;

  if exists (select 1 from public.rsvps where event_id = p_event_id and user_id = p_user_id) then
    raise exception 'Anda sudah terdaftar di event ini';
  end if;

  -- Tahanan milik sendiri yang sudah lewat waktunya dilepas lebih dulu.
  update public.pembayaran
     set status = 'kedaluwarsa'
   where event_id = p_event_id
     and user_id = p_user_id
     and status = 'menunggu'
     and batas_bayar <= now();

  select * into v_aktif
    from public.pembayaran
   where event_id = p_event_id and user_id = p_user_id and status = 'menunggu';
  if found then
    -- Nominal tagihan yang sudah terkirim ke Midtrans tidak bisa diubah lagi.
    -- Daripada diam-diam mengabaikan kodenya, peserta diberi tahu.
    if v_kode is not null and v_kode is distinct from v_aktif.kode_voucher then
      raise exception 'Masih ada tagihan yang berjalan untuk event ini. Selesaikan atau tunggu sampai kedaluwarsa sebelum memakai voucher';
    end if;
    return jsonb_build_object(
      'orderId', v_aktif.order_id,
      'jumlah', v_aktif.jumlah,
      'potongan', v_aktif.potongan,
      'kodeVoucher', v_aktif.kode_voucher,
      'batasBayar', v_aktif.batas_bayar,
      'snapToken', v_aktif.snap_token,
      'judul', v_event.title,
      'nama', v_profil.name,
      'email', v_profil.email
    );
  end if;

  if v_kode is not null then
    -- Dikunci walaupun baris event sudah dikunci: penjagaan berlapis kalau
    -- suatu saat voucher boleh dipakai di beberapa event.
    select * into v_voucher from public.voucher
     where kode = v_kode and event_id = p_event_id
       for update;
    if not found then
      raise exception 'Kode voucher tidak berlaku untuk event ini';
    end if;
    if not v_voucher.aktif then
      raise exception 'Voucher ini sudah tidak berlaku';
    end if;
    if v_voucher.berlaku_sampai is not null and now() > v_voucher.berlaku_sampai then
      raise exception 'Masa berlaku voucher ini sudah lewat';
    end if;
    if v_voucher.kuota is not null and public.voucher_terpakai(v_kode) >= v_voucher.kuota then
      raise exception 'Kuota voucher ini sudah habis';
    end if;
    v_potongan := least(v_voucher.potongan, v_event.harga - 1000);
  end if;

  if v_event.capacity is not null then
    select count(*) into v_terisi
      from public.rsvps
     where event_id = p_event_id and status <> 'waitlist';
    if v_terisi + public.kursi_ditahan(p_event_id) >= v_event.capacity then
      raise exception 'Kuota event ini sudah habis';
    end if;
  end if;

  insert into public.pembayaran (order_id, event_id, user_id, jumlah, batas_bayar, kode_voucher, potongan)
  values (p_order_id, p_event_id, p_user_id, v_event.harga - v_potongan, v_batas, v_kode, v_potongan);

  return jsonb_build_object(
    'orderId', p_order_id,
    'jumlah', v_event.harga - v_potongan,
    'potongan', v_potongan,
    'kodeVoucher', v_kode,
    'batasBayar', v_batas,
    'snapToken', null,
    'judul', v_event.title,
    'nama', v_profil.name,
    'email', v_profil.email
  );
end;
$$;

revoke execute on function public.siapkan_pembayaran(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.siapkan_pembayaran(uuid, uuid, text, text) to service_role;
