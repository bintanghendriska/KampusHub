-- 23_petugas_event.sql
--
-- Petugas event. Jalankan setelah 22_bayar_tunai.sql. Aman dijalankan ulang.
--
-- Sebelumnya hanya penyelenggara event dan admin yang boleh memindai tiket
-- dan menerima uang tunai. Untuk acara besar satu akun tidak cukup, dan
-- meminjamkan kata sandi panitia berarti orang lain ikut bisa mengubah event,
-- melihat pembayaran, dan menghapus peserta.
--
-- Sekarang penyelenggara bisa menambahkan akun lain sebagai petugas di
-- event-nya. Akun apa saja boleh, termasuk peserta umum dari luar kampus;
-- perannya di aplikasi tidak berubah. Tugasnya dipilih per petugas:
--
--   * Check-in: memindai QR, mengetik kode tiket, check-in manual, dan
--     melihat daftar hadir event itu.
--   * Kasir tunai: menerima kode bayar dan mendaftarkan peserta yang datang
--     langsung. Rekap setoran yang terlihat hanya uang yang ia terima sendiri.
--
-- Petugas tidak bisa mengubah atau menghapus event, melihat riwayat
-- pembayaran lengkap, menerbitkan sertifikat, mengatur voucher, atau
-- menambah petugas lain. Haknya berakhir sendiri 1 jam setelah acara
-- selesai, sama dengan tutupnya pindai tiket. Setiap check-in mencatat siapa
-- yang melakukannya, seperti pembayaran tunai yang sudah mencatat penerima.

-- ============================================================
-- 1. Tabel petugas
-- ============================================================

create table if not exists public.petugas_event (
  event_id        uuid not null references public.events (id) on delete cascade,
  user_id         uuid not null references public.profiles (id) on delete cascade,
  tugas_check_in  boolean not null default true,
  tugas_kasir     boolean not null default false,
  ditambah_oleh   uuid references public.profiles (id) on delete set null,
  created_at      timestamptz not null default now(),
  primary key (event_id, user_id),
  constraint petugas_event_ada_tugas check (tugas_check_in or tugas_kasir)
);

create index if not exists petugas_event_user_idx on public.petugas_event (user_id);

alter table public.petugas_event enable row level security;

-- Dibaca oleh petugasnya sendiri, penyelenggara event, dan admin. Tidak ada
-- policy tulis: menambah, mengubah, dan mencabut hanya lewat fungsi di bawah.
drop policy if exists "baca petugas sendiri, penyelenggara, atau admin" on public.petugas_event;
create policy "baca petugas sendiri, penyelenggara, atau admin" on public.petugas_event
  for select to authenticated
  using (
    user_id = auth.uid()
    or public.is_organizer_of(event_id)
    or public.is_admin()
  );

revoke all on public.petugas_event from anon;
revoke insert, update, delete on public.petugas_event from authenticated;
grant select on public.petugas_event to authenticated;

-- Siapa yang mencatat kehadiran. Kosong untuk check-in sebelum migrasi ini.
alter table public.rsvps
  add column if not exists check_in_oleh uuid references public.profiles (id) on delete set null;

-- ============================================================
-- 2. Petugas yang masih bertugas
--
-- Benar jika akun yang masuk adalah petugas event itu dengan tugas yang
-- diminta ('check_in' atau 'kasir'), dan acaranya belum lewat 1 jam dari
-- waktu selesai.
-- ============================================================

create or replace function public.is_petugas_aktif(p_event_id uuid, p_tugas text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1
      from public.petugas_event p
      join public.events e on e.id = p.event_id
     where p.event_id = p_event_id
       and p.user_id = auth.uid()
       and now() <= e.end_date + interval '1 hour'
       and case p_tugas
             when 'check_in' then p.tugas_check_in
             when 'kasir' then p.tugas_kasir
             else false
           end
  );
$$;

revoke execute on function public.is_petugas_aktif(uuid, text) from public, anon;
grant execute on function public.is_petugas_aktif(uuid, text) to authenticated;

-- ============================================================
-- 3. Mengelola petugas (penyelenggara atau admin)
-- ============================================================

create or replace function public.pastikan_pengelola_petugas(p_event_id uuid)
returns public.events
language plpgsql stable security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;
  select * into v_event from public.events where id = p_event_id;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if not (public.is_admin() or v_event.organizer_id = auth.uid()) then
    raise exception 'Hanya penyelenggara event ini atau admin yang bisa mengatur petugas';
  end if;
  return v_event;
end;
$$;

revoke execute on function public.pastikan_pengelola_petugas(uuid) from public, anon, authenticated;

-- Menambah petugas lewat email akunnya, atau mengubah tugas petugas yang
-- sudah ada. Paling banyak 20 petugas per event.
create or replace function public.simpan_petugas(
  p_event_id uuid,
  p_email text,
  p_check_in boolean,
  p_kasir boolean
)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event  public.events%rowtype;
  v_profil public.profiles%rowtype;
  v_email  text := lower(btrim(coalesce(p_email, '')));
  v_baru   boolean;
  v_tugas  text;
begin
  v_event := public.pastikan_pengelola_petugas(p_event_id);
  perform public.batasi('simpan_petugas', auth.uid()::text, 30, 60);

  if v_event.status <> 'approved' then
    raise exception 'Petugas baru bisa ditambahkan setelah event disetujui admin';
  end if;
  if now() > v_event.end_date then
    raise exception 'Event ini sudah selesai';
  end if;
  if not (coalesce(p_check_in, false) or coalesce(p_kasir, false)) then
    raise exception 'Pilih minimal satu tugas';
  end if;
  if coalesce(p_kasir, false) and v_event.harga <= 0 then
    raise exception 'Event ini gratis, jadi tidak perlu kasir tunai';
  end if;
  if v_email = '' then
    raise exception 'Masukkan email akun petugas';
  end if;

  select * into v_profil from public.profiles where lower(email) = v_email limit 1;
  if not found then
    raise exception 'Belum ada akun dengan email itu. Minta petugas membuat akun KampusHub dulu';
  end if;
  if v_profil.id = v_event.organizer_id then
    raise exception 'Penyelenggara event sudah bisa memindai tiket dan menerima uang tunai tanpa menjadi petugas';
  end if;

  v_baru := not exists (
    select 1 from public.petugas_event where event_id = p_event_id and user_id = v_profil.id
  );
  if v_baru and (select count(*) from public.petugas_event where event_id = p_event_id) >= 20 then
    raise exception 'Satu event paling banyak punya 20 petugas';
  end if;

  insert into public.petugas_event (event_id, user_id, tugas_check_in, tugas_kasir, ditambah_oleh)
  values (p_event_id, v_profil.id, coalesce(p_check_in, false), coalesce(p_kasir, false), auth.uid())
  on conflict (event_id, user_id) do update
     set tugas_check_in = excluded.tugas_check_in,
         tugas_kasir = excluded.tugas_kasir;

  v_tugas := concat_ws(' dan ',
    case when coalesce(p_check_in, false) then 'check-in peserta' end,
    case when coalesce(p_kasir, false) then 'kasir tunai' end);

  perform public.kirim_notifikasi(
    v_profil.id,
    p_event_id,
    case when v_baru
      then format('Anda ditambahkan sebagai petugas %s di event "%s". Buka event-nya untuk mulai bertugas.', v_tugas, v_event.title)
      else format('Tugas Anda sebagai petugas di event "%s" diubah menjadi %s.', v_event.title, v_tugas)
    end
  );

  return jsonb_build_object('userId', v_profil.id, 'nama', coalesce(v_profil.name, ''), 'baru', v_baru);
end;
$$;

revoke execute on function public.simpan_petugas(uuid, text, boolean, boolean) from public, anon;
grant execute on function public.simpan_petugas(uuid, text, boolean, boolean) to authenticated;

create or replace function public.cabut_petugas(p_event_id uuid, p_user_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
begin
  v_event := public.pastikan_pengelola_petugas(p_event_id);

  delete from public.petugas_event where event_id = p_event_id and user_id = p_user_id;
  if not found then
    raise exception 'Akun ini bukan petugas di event ini';
  end if;

  perform public.kirim_notifikasi(
    p_user_id,
    p_event_id,
    format('Tugas Anda sebagai petugas di event "%s" sudah dicabut oleh penyelenggara.', v_event.title)
  );
end;
$$;

revoke execute on function public.cabut_petugas(uuid, uuid) from public, anon;
grant execute on function public.cabut_petugas(uuid, uuid) to authenticated;

-- Daftar petugas untuk halaman Tim Petugas, beserta jumlah check-in yang
-- dicatat masing-masing.
create or replace function public.daftar_petugas(p_event_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  perform public.pastikan_pengelola_petugas(p_event_id);

  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'userId', p.user_id,
             'nama', coalesce(pr.name, ''),
             'email', coalesce(pr.email, ''),
             'jenisPeserta', pr.jenis_peserta,
             'tugasCheckIn', p.tugas_check_in,
             'tugasKasir', p.tugas_kasir,
             'ditambahkanPada', p.created_at,
             'jumlahCheckIn', (
               select count(*) from public.rsvps r
                where r.event_id = p.event_id and r.check_in_oleh = p.user_id
             )
           ) order by p.created_at)
      from public.petugas_event p
      join public.profiles pr on pr.id = p.user_id
     where p.event_id = p_event_id
  ), '[]'::jsonb);
end;
$$;

revoke execute on function public.daftar_petugas(uuid) from public, anon;
grant execute on function public.daftar_petugas(uuid) to authenticated;

-- ============================================================
-- 4. Tugas milik akun yang masuk
--
-- Untuk daftar "Tugas Petugas" di menu Pendaftaran Saya. Event yang sudah
-- lewat 1 jam dari waktu selesai tidak ikut, karena haknya sudah berakhir.
-- ============================================================

create or replace function public.tugas_petugas_saya()
returns jsonb
language sql stable security definer set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'eventId', e.id,
           'judul', e.title,
           'mulai', e.date,
           'selesai', e.end_date,
           'lokasi', e.location,
           'penyelenggara', e.organizer_name,
           'tugasCheckIn', p.tugas_check_in,
           'tugasKasir', p.tugas_kasir
         ) order by e.date), '[]'::jsonb)
    from public.petugas_event p
    join public.events e on e.id = p.event_id
   where p.user_id = auth.uid()
     and now() <= e.end_date + interval '1 hour';
$$;

revoke execute on function public.tugas_petugas_saya() from public, anon;
grant execute on function public.tugas_petugas_saya() to authenticated;

-- ============================================================
-- 5. Petugas check-in boleh membaca daftar peserta event-nya
--
-- Sama dengan policy di 08_akses_dan_waktu_selesai.sql, ditambah petugas
-- check-in yang masih bertugas. Daftar ini dipakai halaman Scanner Tiket.
-- ============================================================

drop policy if exists "baca rsvp sendiri, penyelenggara, atau admin" on public.rsvps;
drop policy if exists "baca rsvp sendiri, penyelenggara, petugas, atau admin" on public.rsvps;
create policy "baca rsvp sendiri, penyelenggara, petugas, atau admin" on public.rsvps
  for select to authenticated
  using (
    user_id = auth.uid()
    or public.is_organizer_of(event_id)
    or public.is_admin()
    or public.is_petugas_aktif(event_id, 'check_in')
  );

-- ============================================================
-- 6. Check-in oleh petugas
--
-- Sama dengan versi di 20_notifikasi_check_in.sql, ditambah pencatatan siapa
-- yang melakukan check-in. auth.uid() tetap terbaca di dalam fungsi security
-- definer, jadi tanda tangan fungsinya tidak perlu berubah.
-- ============================================================

create or replace function public.catat_check_in(p_event_id uuid, p_user_id uuid, p_metode text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_rsvp  public.rsvps%rowtype;
  v_event public.events%rowtype;
  v_hasil text := 'baru';
begin
  select * into v_rsvp
    from public.rsvps
   where event_id = p_event_id and user_id = p_user_id
   for update;
  if not found then
    raise exception 'Peserta tidak terdaftar di event ini';
  end if;
  if v_rsvp.status = 'waitlist' then
    raise exception 'Peserta masih di daftar tunggu, belum bisa check-in';
  end if;

  if v_rsvp.status = 'checked-in' then
    v_hasil := 'ulang';
  else
    update public.rsvps
       set status = 'checked-in',
           checked_in_at = now(),
           metode_check_in = p_metode,
           check_in_oleh = auth.uid()
     where event_id = p_event_id and user_id = p_user_id
     returning * into v_rsvp;

    select * into v_event from public.events where id = p_event_id;
    perform public.kirim_notifikasi(
      p_user_id,
      p_event_id,
      format('Kehadiran Anda di "%s" sudah tercatat pukul %s. Selamat menikmati acaranya.',
             v_event.title, public.format_wib(v_rsvp.checked_in_at))
    );
  end if;

  return jsonb_build_object('hasil', v_hasil, 'peserta', to_jsonb(v_rsvp));
end;
$$;

revoke execute on function public.catat_check_in(uuid, uuid, text) from public, anon, authenticated;

-- Sama dengan versi di 14_tiket_dan_check_in.sql. Bedanya hanya kewenangan:
-- petugas check-in yang masih bertugas ikut diizinkan.
create or replace function public.check_in_rsvp(p_event_id uuid, p_ticket text, p_cara text default 'qr')
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_kode  text := public.normalisasi_kode_tiket(p_ticket);
  v_rsvp  public.rsvps%rowtype;
begin
  select * into v_event from public.events where id = p_event_id;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if not (public.is_admin() or v_event.organizer_id = auth.uid()
          or public.is_petugas_aktif(p_event_id, 'check_in')) then
    raise exception 'Hanya penyelenggara, petugas check-in event ini, atau admin yang boleh melakukan check-in';
  end if;

  if now() < v_event.date - interval '2 hours' then
    raise exception 'Check-in baru dibuka 2 jam sebelum acara dimulai';
  end if;
  if now() > v_event.end_date + interval '1 hour' then
    raise exception 'Pindai tiket sudah ditutup karena acara telah selesai. Gunakan check-in manual dari daftar peserta';
  end if;

  if v_kode is null then
    raise exception 'Kode tiket tidak dikenali';
  end if;
  select * into v_rsvp from public.rsvps where kode_tiket = v_kode;
  if not found then
    raise exception 'Kode tiket tidak dikenali';
  end if;
  if v_rsvp.event_id <> p_event_id then
    raise exception 'Tiket ini untuk event lain';
  end if;

  return public.catat_check_in(
    p_event_id,
    v_rsvp.user_id,
    case when p_cara = 'kode' then 'kode' else 'qr' end
  );
end;
$$;

-- Petugas hanya bisa check-in manual selama masih bertugas (sampai 1 jam
-- setelah acara selesai). Penyelenggara dan admin tetap bisa sesudahnya.
create or replace function public.check_in_manual(p_event_id uuid, p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
begin
  select * into v_event from public.events where id = p_event_id;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if not (public.is_admin() or v_event.organizer_id = auth.uid()
          or public.is_petugas_aktif(p_event_id, 'check_in')) then
    raise exception 'Hanya penyelenggara, petugas check-in event ini, atau admin yang boleh melakukan check-in';
  end if;
  if now() < v_event.date - interval '2 hours' then
    raise exception 'Check-in baru dibuka 2 jam sebelum acara dimulai';
  end if;

  return public.catat_check_in(p_event_id, p_user_id, 'manual');
end;
$$;

revoke execute on function public.check_in_rsvp(uuid, text, text) from public, anon;
grant execute on function public.check_in_rsvp(uuid, text, text) to authenticated;
revoke execute on function public.check_in_manual(uuid, uuid) from public, anon;
grant execute on function public.check_in_manual(uuid, uuid) to authenticated;

-- ============================================================
-- 7. Kasir tunai oleh petugas
--
-- Sama dengan versi di 22_bayar_tunai.sql, ditambah petugas kasir yang masih
-- bertugas. Semua fungsi kasir (cek, terima, cari peserta, daftar langsung,
-- rekap) memakai pemeriksaan ini.
-- ============================================================

create or replace function public.pastikan_kasir_tunai(p_event_id uuid)
returns void
language plpgsql stable security definer set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Harus masuk terlebih dahulu';
  end if;
  if not (public.is_admin() or public.is_organizer_of(p_event_id)
          or public.is_petugas_aktif(p_event_id, 'kasir')) then
    raise exception 'Hanya penyelenggara, petugas kasir event ini, atau admin yang bisa menerima pembayaran tunai';
  end if;
end;
$$;

revoke execute on function public.pastikan_kasir_tunai(uuid) from public, anon, authenticated;

-- Penyelenggara dan admin melihat semua uang tunai yang diterima. Petugas
-- kasir hanya melihat uang yang ia terima sendiri.
create or replace function public.rekap_bayar_tunai(p_event_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_semua boolean;
begin
  perform public.pastikan_kasir_tunai(p_event_id);
  v_semua := public.is_admin() or public.is_organizer_of(p_event_id);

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
       and (v_semua or p.diterima_oleh = auth.uid())
  ), '[]'::jsonb);
end;
$$;

revoke execute on function public.rekap_bayar_tunai(uuid) from public, anon;
grant execute on function public.rekap_bayar_tunai(uuid) to authenticated;
