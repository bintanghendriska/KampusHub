-- 22_bayar_tunai.sql
--
-- Penjualan tiket tunai (offline) untuk event berbayar. Jalankan setelah
-- 21_grup_event.sql. Aman dijalankan ulang.
--
-- Peserta tetap harus punya akun, karena tiket, absensi, dan sertifikat
-- terikat ke akun. Perannya tidak berubah: panitia hanya mendaftarkan akun
-- itu ke event setelah uangnya diterima. Ada dua jalur:
--
--   A. Kode bayar tunai. Peserta memesan dari halaman event, sistem menahan
--      satu kursi dan memberi kode TN-XXXX-XXXX yang berlaku 24 jam (paling
--      lama sampai event selesai). Peserta menyerahkan uang dan kodenya ke
--      panitia, panitia memindai atau mengetik kode itu, lalu tiket terbit.
--   B. Daftar langsung. Untuk peserta yang datang ke meja panitia tanpa
--      kode: panitia mencari akunnya lewat email, mencocokkan namanya,
--      menerima uang, lalu tiket terbit saat itu juga.
--
-- Aturan yang sama dengan pembayaran QRIS dan GoPay tetap berlaku: nominal
-- diambil dari harga event (panitia tidak mengetik angka), satu transaksi
-- aktif per peserta per event, kursi yang ditahan ikut dihitung dalam kuota,
-- dan setelah lunas peserta tidak bisa membatalkan sendiri. Tambahannya:
-- setiap pembayaran tunai mencatat siapa yang menerima uangnya, supaya
-- setoran kas tiap panitia bisa dicocokkan. Penerimaan yang keliru hanya bisa
-- dibatalkan admin, dengan alasan yang ikut tercatat.
--
-- Uang tunai tidak lewat Midtrans, jadi Edge Function tidak perlu diubah.
-- Order tunai diawali "TN-", sedangkan notifikasi Midtrans hanya memproses
-- order berawalan "KH-".

-- ============================================================
-- 1. Kolom baru di tabel pembayaran
-- ============================================================

alter table public.pembayaran add column if not exists cara_bayar text not null default 'online';
alter table public.pembayaran drop constraint if exists pembayaran_cara_bayar_check;
alter table public.pembayaran
  add constraint pembayaran_cara_bayar_check check (cara_bayar in ('online', 'tunai'));

-- Kode yang dibawa peserta ke panitia (jalur A). Kosong untuk jalur B dan
-- untuk pembayaran online.
alter table public.pembayaran add column if not exists kode_bayar text;
create unique index if not exists pembayaran_kode_bayar_key
  on public.pembayaran (kode_bayar)
  where kode_bayar is not null;

-- Panitia atau admin yang menerima uang tunainya.
alter table public.pembayaran
  add column if not exists diterima_oleh uuid references public.profiles (id) on delete set null;

-- ============================================================
-- 2. Kode bayar
--
-- Abjad dan panjangnya sama dengan kode tiket, tetapi dicetak dengan awalan
-- TN supaya tidak tertukar dengan tiket (KH). Kode tiket yang tidak sengaja
-- dipindai di halaman kasir ditolak, karena awalannya berbeda.
-- ============================================================

create or replace function public.buat_kode_bayar()
returns text
language plpgsql volatile set search_path = public
as $$
declare
  v_kode text;
begin
  loop
    v_kode := public.buat_kode_tiket();
    exit when not exists (select 1 from public.pembayaran where kode_bayar = v_kode);
  end loop;
  return v_kode;
end;
$$;

revoke execute on function public.buat_kode_bayar() from public, anon, authenticated;

-- "tn 7f3k-9q2m", "TN-7F3K-9Q2M", dan "7F3K9Q2M" semuanya menjadi 7F3K9Q2M.
-- Aturannya sama dengan normalisasiKodeBayar di src/lib/bayar-tunai.ts.
create or replace function public.normalisasi_kode_bayar(p_masukan text)
returns text
language sql immutable
as $$
  select case
    when v ~ '^TN[2-9A-HJKMNP-Z]{8}$' then substr(v, 3)
    when v ~ '^[2-9A-HJKMNP-Z]{8}$' then v
    else null
  end
  from (select upper(regexp_replace(coalesce(p_masukan, ''), '[^A-Za-z0-9]', '', 'g')) as v) s
$$;

revoke execute on function public.normalisasi_kode_bayar(text) from public, anon;
grant execute on function public.normalisasi_kode_bayar(text) to authenticated;

-- ============================================================
-- 3. Syarat membeli tiket tunai
--
-- Dipakai kedua jalur. Mengunci baris event, sehingga dua pembelian kursi
-- terakhir pada detik yang sama diproses berurutan. Kuota tidak diperiksa di
-- sini, karena kode bayar milik peserta sendiri sudah menahan kursi dan tidak
-- boleh membuatnya terhitung dua kali.
--
-- Bedanya untuk panitia: penjualan di meja panitia tetap boleh setelah batas
-- pendaftaran online lewat, selama event belum selesai.
-- ============================================================

create or replace function public.periksa_syarat_tunai(p_event_id uuid, p_user_id uuid, p_oleh_panitia boolean)
returns public.events
language plpgsql security definer set search_path = public
as $$
declare
  v_event  public.events%rowtype;
  v_profil public.profiles%rowtype;
begin
  select * into v_event from public.events where id = p_event_id for update;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if v_event.status <> 'approved' then
    raise exception 'Event belum disetujui';
  end if;
  if v_event.harga <= 0 then
    raise exception 'Event ini gratis, jadi tidak perlu bayar tunai';
  end if;
  if now() > v_event.end_date then
    raise exception 'Event ini sudah selesai';
  end if;
  if not p_oleh_panitia and v_event.rsvp_deadline is not null and now() > v_event.rsvp_deadline then
    raise exception 'Pendaftaran untuk event ini sudah ditutup';
  end if;

  select * into v_profil from public.profiles where id = p_user_id;
  if not found then
    raise exception '%', case when p_oleh_panitia
      then 'Akun peserta ini belum melengkapi profil'
      else 'Lengkapi profil terlebih dahulu' end;
  end if;
  if v_profil.jenis_peserta = 'umum' then
    if not v_event.terbuka_umum then
      raise exception '%', case when p_oleh_panitia
        then 'Event ini khusus mahasiswa UIR, sedangkan akun ini terdaftar sebagai peserta umum'
        else 'Event ini khusus mahasiswa UIR' end;
    end if;
    if coalesce(v_profil.asal_instansi, '') = '' then
      raise exception '%', case when p_oleh_panitia
        then 'Peserta ini belum mengisi asal instansi di profilnya'
        else 'Lengkapi asal instansi di halaman Profil sebelum mendaftar' end;
    end if;
  end if;

  if exists (select 1 from public.rsvps where event_id = p_event_id and user_id = p_user_id) then
    raise exception '%', case when p_oleh_panitia
      then 'Peserta ini sudah terdaftar di event ini'
      else 'Anda sudah terdaftar di event ini' end;
  end if;

  -- Tahanan yang sudah lewat waktunya dilepas lebih dulu, supaya tidak
  -- bertabrakan dengan indeks pembayaran_satu_aktif.
  update public.pembayaran
     set status = 'kedaluwarsa'
   where event_id = p_event_id
     and user_id = p_user_id
     and status = 'menunggu'
     and batas_bayar <= now();

  -- Tagihan QRIS atau GoPay yang masih berjalan sudah terkirim ke Midtrans
  -- dan bisa dibayar kapan saja. Kalau tunai juga diterima, peserta bisa
  -- membayar dua kali.
  if exists (
    select 1 from public.pembayaran
     where event_id = p_event_id and user_id = p_user_id
       and status = 'menunggu' and cara_bayar = 'online'
  ) then
    raise exception '%', case when p_oleh_panitia
      then 'Peserta ini masih punya tagihan QRIS atau GoPay yang belum selesai. Minta peserta menyelesaikannya, atau tunggu sampai tagihannya kedaluwarsa'
      else 'Masih ada tagihan QRIS atau GoPay yang berjalan untuk event ini. Selesaikan atau tunggu sampai kedaluwarsa sebelum memilih bayar tunai' end;
  end if;

  return v_event;
end;
$$;

revoke execute on function public.periksa_syarat_tunai(uuid, uuid, boolean) from public, anon, authenticated;

create or replace function public.pastikan_kuota_tunai(p_event public.events)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_terisi integer;
begin
  if p_event.capacity is null then
    return;
  end if;
  select count(*) into v_terisi
    from public.rsvps
   where event_id = p_event.id and status <> 'waitlist';
  if v_terisi + public.kursi_ditahan(p_event.id) >= p_event.capacity then
    raise exception 'Kuota event ini sudah habis';
  end if;
end;
$$;

revoke execute on function public.pastikan_kuota_tunai(public.events) from public, anon, authenticated;

-- ============================================================
-- 4. Menandai tunai lunas dan menerbitkan tiket
--
-- Inti kedua jalur, dipanggil setelah kewenangan dan syaratnya diperiksa.
-- Kursi tetap diberikan walaupun event penuh, karena kursinya sudah ditahan
-- oleh kode bayar (jalur A) atau kuotanya baru saja diperiksa (jalur B).
-- ============================================================

create or replace function public.lunaskan_tunai(p_order_id text, p_penerima uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_bayar      public.pembayaran%rowtype;
  v_profil     public.profiles%rowtype;
  v_event      public.events%rowtype;
  v_kode_tiket text;
  v_rupiah     text;
begin
  update public.pembayaran
     set status = 'lunas',
         dibayar_pada = now(),
         metode = 'tunai',
         diterima_oleh = p_penerima
   where order_id = p_order_id
     and cara_bayar = 'tunai'
     and status = 'menunggu'
  returning * into v_bayar;
  if not found then
    raise exception 'Tagihan ini sudah tidak menunggu pembayaran';
  end if;

  select * into v_profil from public.profiles where id = v_bayar.user_id;
  select * into v_event from public.events where id = v_bayar.event_id;

  insert into public.rsvps (
    event_id, user_id, user_name, status,
    fakultas, jurusan, angkatan, jenis_peserta, asal_instansi
  )
  values (
    v_bayar.event_id, v_bayar.user_id, coalesce(v_profil.name, ''), 'registered',
    v_profil.fakultas, v_profil.jurusan, v_profil.angkatan,
    v_profil.jenis_peserta, v_profil.asal_instansi
  )
  on conflict (event_id, user_id) do update
    set status = case when public.rsvps.status = 'waitlist' then 'registered' else public.rsvps.status end
  returning kode_tiket into v_kode_tiket;

  v_rupiah := 'Rp ' || replace(to_char(v_bayar.jumlah, 'FM999,999,999'), ',', '.');

  -- Sekaligus menjadi bukti terima untuk peserta.
  perform public.kirim_notifikasi(
    v_bayar.user_id,
    v_bayar.event_id,
    format('Pembayaran tunai %s untuk "%s" sudah diterima panitia. E-tiket Anda sudah terbit.', v_rupiah, v_event.title)
  );

  return jsonb_build_object(
    'orderId', v_bayar.order_id,
    'nama', coalesce(v_profil.name, ''),
    'jenisPeserta', v_profil.jenis_peserta,
    'fakultas', v_profil.fakultas,
    'jurusan', v_profil.jurusan,
    'angkatan', v_profil.angkatan,
    'asalInstansi', v_profil.asal_instansi,
    'jumlah', v_bayar.jumlah,
    'kodeTiket', v_kode_tiket
  );
end;
$$;

revoke execute on function public.lunaskan_tunai(text, uuid) from public, anon, authenticated;

-- Kewenangan yang sama untuk semua fungsi kasir di bawah.
create or replace function public.pastikan_kasir_tunai(p_event_id uuid)
returns void
language plpgsql stable security definer set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;
  if not (public.is_admin() or public.is_organizer_of(p_event_id)) then
    raise exception 'Hanya penyelenggara event ini atau admin yang bisa menerima pembayaran tunai';
  end if;
end;
$$;

revoke execute on function public.pastikan_kasir_tunai(uuid) from public, anon, authenticated;

-- ============================================================
-- 5. Jalur A, sisi peserta: memesan dan membatalkan kode bayar
-- ============================================================

create or replace function public.pesan_bayar_tunai(p_event_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_aktif public.pembayaran%rowtype;
  v_kode  text;
  v_batas timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;

  v_event := public.periksa_syarat_tunai(p_event_id, auth.uid(), false);

  -- Sudah punya kode yang masih berlaku: kembalikan yang sama, jangan menahan
  -- kursi kedua.
  select * into v_aktif
    from public.pembayaran
   where event_id = p_event_id and user_id = auth.uid()
     and status = 'menunggu' and cara_bayar = 'tunai';
  if found then
    return jsonb_build_object(
      'orderId', v_aktif.order_id,
      'kodeBayar', v_aktif.kode_bayar,
      'jumlah', v_aktif.jumlah,
      'batasBayar', v_aktif.batas_bayar
    );
  end if;

  perform public.pastikan_kuota_tunai(v_event);

  v_kode := public.buat_kode_bayar();
  -- 24 jam memberi waktu untuk menemui panitia, tetapi tidak melewati akhir
  -- acara: setelah itu kursinya memang tidak berguna lagi.
  v_batas := least(now() + interval '24 hours', v_event.end_date);

  insert into public.pembayaran (
    order_id, event_id, user_id, jumlah, batas_bayar, cara_bayar, kode_bayar
  )
  values (
    'TN-' || gen_random_uuid(), p_event_id, auth.uid(), v_event.harga, v_batas, 'tunai', v_kode
  )
  returning * into v_aktif;

  return jsonb_build_object(
    'orderId', v_aktif.order_id,
    'kodeBayar', v_aktif.kode_bayar,
    'jumlah', v_aktif.jumlah,
    'batasBayar', v_aktif.batas_bayar
  );
end;
$$;

revoke execute on function public.pesan_bayar_tunai(uuid) from public, anon;
grant execute on function public.pesan_bayar_tunai(uuid) to authenticated;

-- Melepas kursi, misalnya karena peserta ingin membayar dengan QRIS saja.
create or replace function public.batalkan_bayar_tunai(p_event_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;

  update public.pembayaran
     set status = 'gagal'
   where event_id = p_event_id
     and user_id = auth.uid()
     and status = 'menunggu'
     and cara_bayar = 'tunai';
  if not found then
    raise exception 'Tidak ada kode bayar tunai yang masih berlaku untuk event ini';
  end if;
end;
$$;

revoke execute on function public.batalkan_bayar_tunai(uuid) from public, anon;
grant execute on function public.batalkan_bayar_tunai(uuid) to authenticated;

-- ============================================================
-- 6. Jalur A, sisi panitia: memeriksa lalu menerima kode bayar
-- ============================================================

-- Dipanggil setelah kode dipindai, supaya panitia melihat nama dan nominal
-- sebelum menerima uang. Tidak mengubah apa pun.
create or replace function public.cek_kode_bayar(p_event_id uuid, p_kode text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_kode   text;
  v_bayar  public.pembayaran%rowtype;
  v_profil public.profiles%rowtype;
  v_status text;
begin
  perform public.pastikan_kasir_tunai(p_event_id);
  perform public.batasi('cek_kode_bayar', auth.uid()::text, 60, 60);

  v_kode := public.normalisasi_kode_bayar(p_kode);
  if v_kode is null then
    raise exception 'Kode bayar tidak dikenali. Contohnya TN-7F3K-9Q2M';
  end if;

  select * into v_bayar from public.pembayaran where kode_bayar = v_kode;
  if not found then
    raise exception 'Kode bayar tidak ditemukan';
  end if;
  if v_bayar.event_id <> p_event_id then
    raise exception 'Kode bayar ini untuk event lain';
  end if;

  select * into v_profil from public.profiles where id = v_bayar.user_id;

  v_status := case
    when v_bayar.status = 'menunggu' and v_bayar.batas_bayar <= now() then 'kedaluwarsa'
    else v_bayar.status
  end;

  return jsonb_build_object(
    'kodeBayar', v_bayar.kode_bayar,
    'status', v_status,
    'jumlah', v_bayar.jumlah,
    'batasBayar', v_bayar.batas_bayar,
    'dibayarPada', v_bayar.dibayar_pada,
    'nama', coalesce(v_profil.name, ''),
    'jenisPeserta', v_profil.jenis_peserta,
    'fakultas', v_profil.fakultas,
    'jurusan', v_profil.jurusan,
    'angkatan', v_profil.angkatan,
    'asalInstansi', v_profil.asal_instansi
  );
end;
$$;

revoke execute on function public.cek_kode_bayar(uuid, text) from public, anon;
grant execute on function public.cek_kode_bayar(uuid, text) to authenticated;

create or replace function public.terima_bayar_tunai(p_event_id uuid, p_kode text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_kode  text;
  v_event public.events%rowtype;
  v_bayar public.pembayaran%rowtype;
begin
  perform public.pastikan_kasir_tunai(p_event_id);
  perform public.batasi('terima_tunai', auth.uid()::text, 30, 60);

  v_kode := public.normalisasi_kode_bayar(p_kode);
  if v_kode is null then
    raise exception 'Kode bayar tidak dikenali. Contohnya TN-7F3K-9Q2M';
  end if;

  select * into v_event from public.events where id = p_event_id for update;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if now() > v_event.end_date then
    raise exception 'Event ini sudah selesai';
  end if;

  -- Dikunci supaya dua panitia yang menerima kode yang sama bersamaan tidak
  -- sama-sama mencatat uang masuk.
  select * into v_bayar from public.pembayaran where kode_bayar = v_kode for update;
  if not found then
    raise exception 'Kode bayar tidak ditemukan';
  end if;
  if v_bayar.event_id <> p_event_id then
    raise exception 'Kode bayar ini untuk event lain';
  end if;
  if v_bayar.status = 'lunas' then
    raise exception 'Kode bayar ini sudah dibayar pada % WIB. Jangan terima uangnya lagi',
      to_char(v_bayar.dibayar_pada at time zone 'Asia/Jakarta', 'DD-MM-YYYY HH24.MI');
  end if;
  if v_bayar.status <> 'menunggu' or v_bayar.batas_bayar <= now() then
    raise exception 'Kode bayar ini sudah dibatalkan atau kedaluwarsa. Minta peserta membuat kode baru dari halaman event';
  end if;

  return public.lunaskan_tunai(v_bayar.order_id, auth.uid());
end;
$$;

revoke execute on function public.terima_bayar_tunai(uuid, text) from public, anon;
grant execute on function public.terima_bayar_tunai(uuid, text) to authenticated;

-- ============================================================
-- 7. Jalur B: panitia mendaftarkan peserta yang datang langsung
-- ============================================================

-- Mencari akun dari email supaya panitia bisa mencocokkan namanya dengan
-- orang di depannya. Hanya nama dan asal yang ditampilkan. Dibatasi 20
-- pencarian per menit supaya tidak dipakai menebak-nebak email.
create or replace function public.cari_peserta_tunai(p_event_id uuid, p_email text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_profil public.profiles%rowtype;
  v_email  text := lower(btrim(coalesce(p_email, '')));
begin
  perform public.pastikan_kasir_tunai(p_event_id);
  perform public.batasi('cari_peserta_tunai', auth.uid()::text, 20, 60);

  if v_email = '' then
    raise exception 'Masukkan email akun peserta';
  end if;

  select * into v_profil from public.profiles where lower(email) = v_email limit 1;
  if not found then
    raise exception 'Belum ada akun dengan email itu. Minta peserta membuat akun KampusHub dulu, lalu cari lagi';
  end if;

  return jsonb_build_object(
    'userId', v_profil.id,
    'nama', coalesce(v_profil.name, ''),
    'jenisPeserta', v_profil.jenis_peserta,
    'fakultas', v_profil.fakultas,
    'jurusan', v_profil.jurusan,
    'angkatan', v_profil.angkatan,
    'asalInstansi', v_profil.asal_instansi,
    'sudahTerdaftar', exists (
      select 1 from public.rsvps where event_id = p_event_id and user_id = v_profil.id
    )
  );
end;
$$;

revoke execute on function public.cari_peserta_tunai(uuid, text) from public, anon;
grant execute on function public.cari_peserta_tunai(uuid, text) to authenticated;

create or replace function public.daftarkan_bayar_tunai(p_event_id uuid, p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_aktif public.pembayaran%rowtype;
  v_order text;
begin
  perform public.pastikan_kasir_tunai(p_event_id);
  perform public.batasi('terima_tunai', auth.uid()::text, 30, 60);

  v_event := public.periksa_syarat_tunai(p_event_id, p_user_id, true);

  -- Peserta ternyata sudah punya kode bayar: lunasi kode itu, supaya kursinya
  -- tidak terhitung dua kali.
  select * into v_aktif
    from public.pembayaran
   where event_id = p_event_id and user_id = p_user_id
     and status = 'menunggu' and cara_bayar = 'tunai'
     for update;
  if found then
    return public.lunaskan_tunai(v_aktif.order_id, auth.uid());
  end if;

  perform public.pastikan_kuota_tunai(v_event);

  v_order := 'TN-' || gen_random_uuid();
  insert into public.pembayaran (order_id, event_id, user_id, jumlah, batas_bayar, cara_bayar)
  values (v_order, p_event_id, p_user_id, v_event.harga, now() + interval '5 minutes', 'tunai');

  return public.lunaskan_tunai(v_order, auth.uid());
end;
$$;

revoke execute on function public.daftarkan_bayar_tunai(uuid, uuid) from public, anon;
grant execute on function public.daftarkan_bayar_tunai(uuid, uuid) to authenticated;

-- ============================================================
-- 8. Rekap setoran kas
--
-- Semua pembayaran tunai yang lunas, beserta nama penerima uangnya. Jumlah
-- per penerima dicocokkan dengan uang yang disetor ke bendahara.
-- ============================================================

create or replace function public.rekap_bayar_tunai(p_event_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  perform public.pastikan_kasir_tunai(p_event_id);

  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'orderId', p.order_id,
             'nama', coalesce(peserta.name, ''),
             'jumlah', p.jumlah,
             'dibayarPada', p.dibayar_pada,
             'penerimaId', p.diterima_oleh,
             'penerima', coalesce(penerima.name, 'Akun sudah dihapus'),
             'jalur', case when p.kode_bayar is null then 'langsung' else 'kode' end
           ) order by p.dibayar_pada desc)
      from public.pembayaran p
      left join public.profiles peserta on peserta.id = p.user_id
      left join public.profiles penerima on penerima.id = p.diterima_oleh
     where p.event_id = p_event_id
       and p.cara_bayar = 'tunai'
       and p.status = 'lunas'
  ), '[]'::jsonb);
end;
$$;

revoke execute on function public.rekap_bayar_tunai(uuid) from public, anon;
grant execute on function public.rekap_bayar_tunai(uuid) to authenticated;

-- ============================================================
-- 9. Membatalkan pembayaran tunai yang salah diterima
--
-- Misalnya panitia menekan Terima padahal uangnya belum diserahkan. Hanya
-- admin yang boleh, supaya panitia tidak bisa menghapus jejak uang yang sudah
-- ia terima. Barisnya tidak dihapus: statusnya menjadi gagal dan alasannya
-- dicatat, sehingga riwayatnya tetap terbaca. Ditolak kalau peserta sudah
-- hadir atau sertifikatnya sudah dibuat, karena itu berarti tiketnya sudah
-- benar-benar dipakai.
-- ============================================================

alter table public.pembayaran
  add column if not exists dibatalkan_oleh uuid references public.profiles (id) on delete set null;
alter table public.pembayaran add column if not exists dibatalkan_pada timestamptz;
alter table public.pembayaran add column if not exists alasan_batal text;

create or replace function public.batalkan_terima_tunai(p_order_id text, p_alasan text)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_bayar  public.pembayaran%rowtype;
  v_event  public.events%rowtype;
  v_rsvp   public.rsvps%rowtype;
  v_alasan text := btrim(coalesce(p_alasan, ''));
  v_rupiah text;
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;
  if not public.is_admin() then
    raise exception 'Hanya admin yang bisa membatalkan pembayaran tunai yang sudah diterima';
  end if;
  if char_length(v_alasan) < 10 then
    raise exception 'Tuliskan alasan pembatalan, minimal 10 karakter';
  end if;

  select * into v_bayar from public.pembayaran where order_id = p_order_id for update;
  if not found or v_bayar.cara_bayar <> 'tunai' then
    raise exception 'Pembayaran tunai tidak ditemukan';
  end if;
  if v_bayar.status <> 'lunas' then
    raise exception 'Pembayaran ini belum lunas atau sudah dibatalkan';
  end if;

  select * into v_rsvp from public.rsvps
   where event_id = v_bayar.event_id and user_id = v_bayar.user_id
     for update;
  if found and v_rsvp.status = 'checked-in' then
    raise exception 'Peserta sudah tercatat hadir, jadi pembayarannya tidak bisa dibatalkan';
  end if;
  if exists (select 1 from public.sertifikat where event_id = v_bayar.event_id and user_id = v_bayar.user_id) then
    raise exception 'Sertifikat peserta ini sudah dibuat, jadi pembayarannya tidak bisa dibatalkan';
  end if;

  update public.pembayaran
     set status = 'gagal',
         dibatalkan_oleh = auth.uid(),
         dibatalkan_pada = now(),
         alasan_batal = v_alasan
   where order_id = p_order_id;

  delete from public.rsvps where event_id = v_bayar.event_id and user_id = v_bayar.user_id;

  select * into v_event from public.events where id = v_bayar.event_id;
  v_rupiah := 'Rp ' || replace(to_char(v_bayar.jumlah, 'FM999,999,999'), ',', '.');

  perform public.kirim_notifikasi(
    v_bayar.user_id,
    v_bayar.event_id,
    format('Pembayaran tunai %s untuk "%s" dibatalkan admin dan e-tiket Anda tidak berlaku lagi. Alasan: %s',
      v_rupiah, v_event.title, v_alasan)
  );
  if v_bayar.diterima_oleh is not null and v_bayar.diterima_oleh <> auth.uid() then
    perform public.kirim_notifikasi(
      v_bayar.diterima_oleh,
      v_bayar.event_id,
      format('Pembayaran tunai %s yang Anda terima di "%s" dibatalkan admin. Alasan: %s',
        v_rupiah, v_event.title, v_alasan)
    );
  end if;
end;
$$;

revoke execute on function public.batalkan_terima_tunai(text, text) from public, anon;
grant execute on function public.batalkan_terima_tunai(text, text) to authenticated;

-- ============================================================
-- 10. siapkan_pembayaran menolak peserta yang sedang memegang kode tunai
--
-- Sama dengan versi di migrasi 19, ditambah satu pemeriksaan. Tanpa ini,
-- tagihan tunai yang masih menunggu dikembalikan sebagai "transaksi yang
-- masih berlaku", lalu Edge Function meminta token Midtrans untuk order TN-.
-- ============================================================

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
    if v_aktif.cara_bayar = 'tunai' then
      raise exception 'Anda sudah memilih bayar tunai untuk event ini. Batalkan kode bayar tunainya dulu kalau ingin membayar dengan QRIS atau GoPay';
    end if;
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
