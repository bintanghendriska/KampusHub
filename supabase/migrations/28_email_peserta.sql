-- Email pendaftar untuk unduhan data peserta (CSV).
--
-- Email ada di tabel profiles, yang hanya bisa dibaca pemiliknya dan admin.
-- Fungsi ini membuka email pendaftar satu event hanya untuk penyelenggara
-- event itu dan admin. Petugas event tidak termasuk: unduhan data peserta
-- bukan bagian dari tugas check-in atau kasir.
--
-- Jalankan setelah migrasi 01 sampai 27.

create or replace function public.email_peserta_event(p_event_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_organizer uuid;
  v_hasil     jsonb;
begin
  select organizer_id into v_organizer from public.events where id = p_event_id;
  if not found then
    raise exception 'Event tidak ditemukan';
  end if;
  if not (public.is_admin() or v_organizer = auth.uid()) then
    raise exception 'Hanya penyelenggara event ini atau admin yang bisa mengunduh email peserta';
  end if;
  perform public.batasi('email_peserta', auth.uid()::text, 30, 60);

  select coalesce(jsonb_agg(jsonb_build_object('userId', r.user_id, 'email', coalesce(p.email, ''))), '[]'::jsonb)
    into v_hasil
    from public.rsvps r
    left join public.profiles p on p.id = r.user_id
   where r.event_id = p_event_id;

  return v_hasil;
end;
$$;

revoke execute on function public.email_peserta_event(uuid) from public, anon;
grant execute on function public.email_peserta_event(uuid) to authenticated;
