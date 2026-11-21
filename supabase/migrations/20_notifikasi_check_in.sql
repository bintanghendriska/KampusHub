-- 20_notifikasi_check_in.sql
--
-- Kabar check-in untuk peserta.
--
-- Sebelumnya pemindaian QR hanya memberi umpan balik ke panitia: nama peserta,
-- warna hasil, dan suara di halaman pemindai. Dari sisi peserta tidak terjadi
-- apa-apa, padahal dialah yang berdiri di meja penerima tamu dan ingin tahu
-- kehadirannya sudah tercatat atau belum. Semua kejadian penting lain sudah
-- dikabari (pendaftar baru, naik dari daftar tunggu, pembayaran lunas,
-- sertifikat terbit); check-in satu-satunya yang terlewat.
--
-- Dua bagian:
--   1. catat_check_in mengirim notifikasi, hanya pada check-in baru.
--   2. Tabel rsvps ikut disiarkan, supaya layar e-tiket berganti menjadi cap
--      hadir tanpa peserta memuat ulang halaman.

-- ============================================================
-- 1. Notifikasi saat kehadiran tercatat
--
-- Sama dengan versi di 14_tiket_dan_check_in.sql, ditambah satu pengiriman
-- notifikasi di cabang check-in baru. Pindai ulang sengaja tidak mengabari
-- lagi: peserta yang tiketnya dipindai dua kali tidak perlu dua kabar.
--
-- Notifikasi dikirim di dalam transaksi yang sama dengan perubahan status,
-- jadi tidak mungkin ada kehadiran yang tercatat tanpa kabarnya, maupun
-- sebaliknya.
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
           metode_check_in = p_metode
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

-- ============================================================
-- 2. Pendaftaran ikut disiarkan
--
-- Dipakai layar e-tiket: selama dialognya terbuka, peserta berlangganan
-- barisnya sendiri, jadi QR berganti menjadi cap hadir pada detik yang sama
-- panitia memindainya.
--
-- Aman dari sisi privasi karena siaran tetap tunduk pada policy "baca rsvp
-- sendiri, penyelenggara, atau admin" (migrasi 08): peserta hanya menerima
-- barisnya sendiri, penyelenggara hanya baris event yang dikelolanya. Pola
-- yang sama sudah dipakai tabel notifications sejak migrasi 01.
--
-- Dibungkus pemeriksaan supaya berkas ini tetap aman dijalankan ulang;
-- menambahkan tabel yang sudah terdaftar akan melempar galat.
-- ============================================================

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime'
       and schemaname = 'public'
       and tablename = 'rsvps'
  ) then
    alter publication supabase_realtime add table public.rsvps;
  end if;
end;
$$;
