-- 25_check_out.sql
--
-- Check-out: absen kedua menjelang acara selesai.
--
-- Sebelumnya kehadiran cukup sekali pindai di pintu masuk, jadi peserta bisa
-- check-in lalu langsung pulang dan tetap mendapat sertifikat. Penyelenggara
-- sekarang bisa mewajibkan check-out per event. Di event seperti itu,
-- sertifikat hanya untuk peserta yang check-in dan check-out. Peserta yang
-- tidak check-out tetap dihitung hadir di analitik dan tetap boleh memberi
-- ulasan.
--
-- Cara utama: panitia menampilkan QR di layar (TV atau proyektor), dan peserta
-- memindainya dengan ponsel masing-masing. Tidak ada antrean di pintu keluar.
-- Isi QR berganti tiap 30 detik, jadi foto QR yang dikirim ke teman yang
-- sudah pulang cepat basi. Cadangannya: petugas memindai e-tiket seperti saat
-- check-in, atau mencatat check-out manual dari daftar peserta.
--
-- Jendela: dibuka 30 menit sebelum acara selesai, ditutup 1 jam setelahnya.
-- Check-out manual oleh penyelenggara tetap bisa sesudahnya. Angka yang sama
-- dipakai src/lib/check-in.ts.
--
-- Jalankan setelah migrasi 01 sampai 24.

-- ============================================================
-- 1. Kolom
-- ============================================================

alter table public.events add column if not exists wajib_check_out boolean not null default false;

alter table public.rsvps add column if not exists checked_out_at timestamptz;
alter table public.rsvps add column if not exists metode_check_out text;
alter table public.rsvps
  add column if not exists check_out_oleh uuid references public.profiles (id) on delete set null;

alter table public.rsvps drop constraint if exists rsvps_metode_check_out_check;
alter table public.rsvps
  add constraint rsvps_metode_check_out_check
  check (metode_check_out is null or metode_check_out in ('layar', 'qr', 'kode', 'manual'));

-- events_with_counts memakai e.*, yang dikunci saat view dibuat. Tanpa dibuat
-- ulang, kolom wajib_check_out tidak ikut terbaca aplikasi.
drop view if exists public.events_with_counts;
create view public.events_with_counts
with (security_invoker = true) as
select
  e.*,
  public.jumlah_peserta(e.id, false) as attendee_count,
  public.jumlah_peserta(e.id, true)  as waitlist_count,
  (select count(*) from public.reviews rv
    where rv.event_id = e.id)::int as rating_count,
  (select coalesce(sum(rv.rating), 0) from public.reviews rv
    where rv.event_id = e.id)::int as rating_sum,
  public.kursi_ditahan(e.id) as kursi_ditahan
from public.events e;

grant select on public.events_with_counts to authenticated;

-- ============================================================
-- 2. Kunci QR layar
--
-- Disimpan terpisah dari events karena events bisa dibaca semua pengguna.
-- RLS aktif tanpa policy: hanya fungsi security definer di bawah yang bisa
-- membacanya.
-- ============================================================

create table if not exists public.kunci_check_out (
  event_id uuid primary key references public.events (id) on delete cascade,
  -- gen_random_uuid memakai pembangkit acak yang aman; dua UUID = 244 bit acak.
  rahasia  text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
);

alter table public.kunci_check_out enable row level security;

-- Token untuk satu jendela 30 detik. Memakai sha256 bawaan Postgres supaya
-- tidak bergantung pada skema tempat pgcrypto dipasang.
create or replace function public.token_check_out(p_event_id uuid, p_slot bigint)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_rahasia text;
begin
  insert into public.kunci_check_out (event_id) values (p_event_id)
  on conflict (event_id) do nothing;
  select rahasia into v_rahasia from public.kunci_check_out where event_id = p_event_id;

  return left(encode(sha256(convert_to(v_rahasia || ':' || p_slot::text, 'UTF8')), 'hex'), 10);
end;
$$;

revoke execute on function public.token_check_out(uuid, bigint) from public, anon, authenticated;

create or replace function public.slot_check_out_sekarang()
returns bigint
language sql stable
as $$ select floor(extract(epoch from now()) / 30)::bigint $$;

-- ============================================================
-- 3. Inti check-out
--
-- Sama polanya dengan catat_check_in (23_petugas_event.sql). Tidak memeriksa
-- kewenangan, jadi hanya boleh dipanggil fungsi lain di bawah.
-- ============================================================

create or replace function public.catat_check_out(p_event_id uuid, p_user_id uuid, p_metode text)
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
  if v_rsvp.status <> 'checked-in' then
    raise exception 'Peserta belum check-in, jadi belum bisa check-out';
  end if;

  if v_rsvp.checked_out_at is not null then
    v_hasil := 'ulang';
  else
    update public.rsvps
       set checked_out_at = now(),
           metode_check_out = p_metode,
           check_out_oleh = auth.uid()
     where event_id = p_event_id and user_id = p_user_id
     returning * into v_rsvp;

    select * into v_event from public.events where id = p_event_id;
    perform public.kirim_notifikasi(
      p_user_id,
      p_event_id,
      format('Check-out Anda di "%s" tercatat pukul %s. Terima kasih sudah hadir sampai akhir.',
             v_event.title, public.format_wib(v_rsvp.checked_out_at))
    );
  end if;

  return jsonb_build_object('hasil', v_hasil, 'peserta', to_jsonb(v_rsvp));
end;
$$;

revoke execute on function public.catat_check_out(uuid, uuid, text) from public, anon, authenticated;

-- Event harus mewajibkan check-out, dan sekarang harus di dalam jendelanya.
-- p_tanpa_tutup untuk check-out manual, yang tetap bisa setelah jendela tutup.
create or replace function public.pastikan_jendela_check_out(p_event public.events, p_tanpa_tutup boolean default false)
returns void
language plpgsql stable
as $$
begin
  if not p_event.wajib_check_out then
    raise exception 'Event ini tidak memakai check-out';
  end if;
  if now() < p_event.end_date - interval '30 minutes' then
    raise exception 'Check-out baru dibuka 30 menit sebelum acara selesai';
  end if;
  if not p_tanpa_tutup and now() > p_event.end_date + interval '1 hour' then
    raise exception 'Check-out sudah ditutup. Minta penyelenggara mencatat check-out manual';
  end if;
end;
$$;

revoke execute on function public.pastikan_jendela_check_out(public.events, boolean) from public, anon, authenticated;

-- Penyelenggara, petugas check-in yang masih bertugas, atau admin.
create or replace function public.pastikan_pencatat_kehadiran(p_event_id uuid)
returns public.events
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
    raise exception 'Hanya penyelenggara, petugas check-in event ini, atau admin yang boleh mencatat check-out';
  end if;
  return v_event;
end;
$$;

revoke execute on function public.pastikan_pencatat_kehadiran(uuid) from public, anon, authenticated;

-- ============================================================
-- 4. Jalur untuk panitia
-- ============================================================

-- Token yang sedang berlaku untuk halaman Layar Check-out.
create or replace function public.layar_check_out(p_event_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_slot  bigint := public.slot_check_out_sekarang();
begin
  v_event := public.pastikan_pencatat_kehadiran(p_event_id);
  perform public.pastikan_jendela_check_out(v_event);

  return jsonb_build_object(
    'token',         public.token_check_out(p_event_id, v_slot),
    'berlakuSampai', to_timestamp((v_slot + 1) * 30)
  );
end;
$$;

-- Cadangan: petugas memindai e-tiket (p_cara 'qr') atau mengetik kodenya ('kode').
create or replace function public.check_out_rsvp(p_event_id uuid, p_ticket text, p_cara text default 'qr')
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_kode  text := public.normalisasi_kode_tiket(p_ticket);
  v_rsvp  public.rsvps%rowtype;
begin
  v_event := public.pastikan_pencatat_kehadiran(p_event_id);
  perform public.pastikan_jendela_check_out(v_event);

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

  return public.catat_check_out(
    p_event_id,
    v_rsvp.user_id,
    case when p_cara = 'kode' then 'kode' else 'qr' end
  );
end;
$$;

-- Check-out dari daftar peserta. Tetap bisa setelah jendela tutup, misalnya
-- untuk peserta yang benar-benar hadir sampai akhir tapi ponselnya mati.
-- Petugas sendiri hanya bertugas sampai 1 jam setelah acara selesai.
create or replace function public.check_out_manual(p_event_id uuid, p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
begin
  v_event := public.pastikan_pencatat_kehadiran(p_event_id);
  perform public.pastikan_jendela_check_out(v_event, true);

  return public.catat_check_out(p_event_id, p_user_id, 'manual');
end;
$$;

-- ============================================================
-- 5. Jalur untuk peserta: memindai QR di layar
-- ============================================================

create or replace function public.check_out_mandiri(p_event_id uuid, p_token text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_slot  bigint := public.slot_check_out_sekarang();
begin
  if auth.uid() is null then
    raise exception 'Silakan masuk dulu untuk check-out';
  end if;
  -- Token hanya 10 karakter, jadi tebakan beruntun dibatasi.
  perform public.batasi('check_out_mandiri', auth.uid()::text, 10, 60);

  select * into v_event from public.events where id = p_event_id;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  perform public.pastikan_jendela_check_out(v_event);

  -- Slot sebelumnya ikut diterima, untuk peserta yang memindai tepat saat
  -- QR berganti. Jadi satu QR berlaku 30 sampai 60 detik.
  if p_token is null or lower(trim(p_token)) not in (
    public.token_check_out(p_event_id, v_slot),
    public.token_check_out(p_event_id, v_slot - 1)
  ) then
    raise exception 'QR check-out sudah kedaluwarsa. Pindai lagi QR yang sedang tampil di layar';
  end if;

  return public.catat_check_out(p_event_id, auth.uid(), 'layar');
end;
$$;

revoke execute on function public.layar_check_out(uuid) from public, anon;
grant execute on function public.layar_check_out(uuid) to authenticated;
revoke execute on function public.check_out_rsvp(uuid, text, text) from public, anon;
grant execute on function public.check_out_rsvp(uuid, text, text) to authenticated;
revoke execute on function public.check_out_manual(uuid, uuid) from public, anon;
grant execute on function public.check_out_manual(uuid, uuid) to authenticated;
revoke execute on function public.check_out_mandiri(uuid, text) from public, anon;
grant execute on function public.check_out_mandiri(uuid, text) to authenticated;

-- ============================================================
-- 6. Sertifikat: di event yang mewajibkan check-out, hadir berarti
--    check-in dan check-out
--
-- Sama dengan versi di 13_sertifikat.sql, ditambah syarat check-out.
-- ============================================================

create or replace function public.hadir_penuh(p_rsvp public.rsvps, p_event public.events)
returns boolean
language sql stable
as $$
  select p_rsvp.status = 'checked-in'
     and (not p_event.wajib_check_out or p_rsvp.checked_out_at is not null)
$$;

create or replace function public.sinkronkan_peserta_sertifikat(p_event_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
begin
  v_event := public.pastikan_pengelola_event(p_event_id);
  perform public.batasi('sinkron_sertifikat', auth.uid()::text, 10, 60);

  if now() <= v_event.end_date then
    raise exception 'Sertifikat baru bisa disiapkan setelah event selesai';
  end if;

  -- Yang hadir. Di event yang mewajibkan check-out, yang tidak check-out
  -- tidak dibuatkan; penyelenggara bisa mencatat check-out manual lalu
  -- menyinkronkan ulang.
  insert into public.sertifikat (event_id, user_id, dasar, status)
  select r.event_id, r.user_id, 'hadir', 'menunggu'
    from public.rsvps r
   where r.event_id = p_event_id and public.hadir_penuh(r, v_event)
  on conflict (event_id, user_id) do nothing;

  -- Yang tadinya menunggu konfirmasi ternyata sudah hadir (misalnya
  -- dicatat manual belakangan): tidak perlu disetujui lagi.
  update public.sertifikat s
     set dasar = 'hadir', status = 'menunggu'
   where s.event_id = p_event_id
     and s.status = 'perlu_konfirmasi'
     and exists (
       select 1 from public.rsvps r
        where r.event_id = s.event_id and r.user_id = s.user_id and public.hadir_penuh(r, v_event)
     );

  -- Sudah membayar tapi tidak check-in: panitia yang memutuskan.
  insert into public.sertifikat (event_id, user_id, dasar, status)
  select r.event_id, r.user_id, 'konfirmasi_panitia', 'perlu_konfirmasi'
    from public.rsvps r
   where r.event_id = p_event_id
     and r.status = 'registered'
     and exists (
       select 1 from public.pembayaran p
        where p.event_id = r.event_id and p.user_id = r.user_id and p.status = 'lunas'
     )
  on conflict (event_id, user_id) do nothing;

  return public.ringkasan_sertifikat(p_event_id);
end;
$$;

revoke execute on function public.sinkronkan_peserta_sertifikat(uuid) from public, anon;
grant execute on function public.sinkronkan_peserta_sertifikat(uuid) to authenticated;

create or replace function public.verifikasi_sertifikat(p_kode text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event_id   uuid;
  v_user_id    uuid;
  v_event      public.events%rowtype;
  v_rsvp       public.rsvps%rowtype;
  v_sertifikat public.sertifikat%rowtype;
begin
  begin
    perform public.batasi('verifikasi_sertifikat', coalesce(public.ip_peminta(), 'tanpa-ip'), 30, 60);
  exception when others then
    return jsonb_build_object('hasil', 'terlalu_sering');
  end;

  if p_kode ~ '^[0-9a-f]{32}$' then
    select * into v_sertifikat
      from public.sertifikat
     where kode_verifikasi = p_kode and status = 'jadi' and diterbitkan_pada is not null;
    if not found then
      return jsonb_build_object('hasil', 'tidak_ditemukan');
    end if;

    select * into v_event from public.events where id = v_sertifikat.event_id;
    select * into v_rsvp from public.rsvps
     where event_id = v_sertifikat.event_id and user_id = v_sertifikat.user_id;

    return jsonb_build_object(
      'hasil',         'sah',
      'nomor',         v_sertifikat.nomor,
      'namaPeserta',   v_sertifikat.nama_peserta,
      'waktuCheckIn',  v_rsvp.checked_in_at,
      'judulEvent',    v_event.title,
      'mulaiEvent',    v_event.date,
      'selesaiEvent',  v_event.end_date,
      'penyelenggara', v_event.organizer_name
    );
  end if;

  -- Kode lama.
  if p_kode is null or strpos(p_kode, '_') = 0 then
    return jsonb_build_object('hasil', 'format_salah');
  end if;

  begin
    v_event_id := split_part(p_kode, '_', 1)::uuid;
    v_user_id  := substr(p_kode, strpos(p_kode, '_') + 1)::uuid;
  exception when others then
    return jsonb_build_object('hasil', 'format_salah');
  end;

  select * into v_event from public.events where id = v_event_id and status = 'approved';
  if not found then
    return jsonb_build_object('hasil', 'tidak_ditemukan');
  end if;

  select * into v_rsvp from public.rsvps where event_id = v_event_id and user_id = v_user_id;
  if not found then
    return jsonb_build_object('hasil', 'tidak_ditemukan');
  end if;
  if not public.hadir_penuh(v_rsvp, v_event) then
    return jsonb_build_object('hasil', 'tidak_hadir');
  end if;
  if now() <= v_event.end_date then
    return jsonb_build_object('hasil', 'belum_selesai');
  end if;

  return jsonb_build_object(
    'hasil',         'sah',
    'namaPeserta',   v_rsvp.user_name,
    'waktuCheckIn',  v_rsvp.checked_in_at,
    'judulEvent',    v_event.title,
    'mulaiEvent',    v_event.date,
    'selesaiEvent',  v_event.end_date,
    'penyelenggara', v_event.organizer_name
  );
end;
$$;

grant execute on function public.verifikasi_sertifikat(text) to anon, authenticated;
