-- 26_check_out_2_jam.sql
--
-- Check-out dibuka 2 jam sebelum acara selesai (sebelumnya 30 menit), sama
-- panjangnya dengan jendela check-in sebelum acara mulai. Untuk acara yang
-- lebih pendek dari 2 jam, check-out baru dibuka saat acara mulai, supaya
-- peserta tidak bisa check-in lalu langsung check-out sebelum acara berjalan.
-- Angka yang sama dipakai src/lib/check-in.ts.
--
-- Jalankan setelah migrasi 01 sampai 25.

create or replace function public.pastikan_jendela_check_out(p_event public.events, p_tanpa_tutup boolean default false)
returns void
language plpgsql stable
as $$
begin
  if not p_event.wajib_check_out then
    raise exception 'Event ini tidak memakai check-out';
  end if;
  if now() < greatest(p_event.date, p_event.end_date - interval '2 hours') then
    raise exception 'Check-out baru dibuka 2 jam sebelum acara selesai, dan tidak sebelum acara dimulai';
  end if;
  if not p_tanpa_tutup and now() > p_event.end_date + interval '1 hour' then
    raise exception 'Check-out sudah ditutup. Minta penyelenggara mencatat check-out manual';
  end if;
end;
$$;

revoke execute on function public.pastikan_jendela_check_out(public.events, boolean) from public, anon, authenticated;
