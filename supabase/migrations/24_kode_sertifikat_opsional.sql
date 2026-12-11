-- Kode event sertifikat menjadi tidak wajib, dan huruf arcade untuk nama.
--
-- Sebelumnya setiap event harus punya kode (misalnya SNT) supaya sertifikat
-- bernomor KH/{tahun}/{kode}/{urut}. Sekarang kode boleh dikosongkan:
-- sertifikat tetap terbit dan tetap bisa dicek keasliannya lewat tautan
-- verifikasi, hanya saja tanpa nomor. Kode tetap dikunci begitu sertifikat
-- pertama mulai dibuat, termasuk dari kosong ke terisi.
--
-- Nama peserta juga boleh memakai huruf piksel Press Start 2P. Berkas hurufnya
-- ikut dibangun bersama aplikasi; database hanya perlu menerima nilainya.
--
-- Jalankan setelah migrasi 01 sampai 23.

alter table public.pengaturan_sertifikat alter column kode_event drop not null;

alter table public.pengaturan_sertifikat drop constraint if exists pengaturan_sertifikat_huruf_check;
alter table public.pengaturan_sertifikat add constraint pengaturan_sertifikat_huruf_check
  check (huruf in ('Helvetica', 'Helvetica-Bold', 'Times-Roman', 'Times-Bold', 'Courier', 'Courier-Bold', 'PressStart2P'));

create or replace function public.simpan_pengaturan_sertifikat(
  p_event_id        uuid,
  p_kode_event      text,
  p_template_path   text,
  p_posisi_x        numeric,
  p_posisi_y        numeric,
  p_ukuran_huruf    integer,
  p_huruf           text,
  p_warna           text,
  p_perataan        text,
  p_tampilkan_nomor boolean
)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_event     public.events%rowtype;
  v_kode      text := nullif(upper(trim(coalesce(p_kode_event, ''))), '');
  v_kode_lama text;
begin
  v_event := public.pastikan_pengelola_event(p_event_id);
  perform public.batasi('pengaturan_sertifikat', auth.uid()::text, 20, 60);

  -- Kode boleh kosong: sertifikat lalu terbit tanpa nomor.
  if v_kode is not null and v_kode !~ '^[A-Z0-9]{2,10}$' then
    raise exception 'Kode event harus 2 sampai 10 huruf besar atau angka, misalnya SNT';
  end if;

  -- Nomor berbentuk KH/{tahun}/{kode}/{urut}, jadi dua event di tahun yang
  -- sama tidak boleh memakai kode yang sama.
  if v_kode is not null and exists (
    select 1
      from public.pengaturan_sertifikat p
      join public.events e on e.id = p.event_id
     where p.kode_event = v_kode
       and p.event_id <> p_event_id
       and to_char(e.date at time zone 'Asia/Jakarta', 'YYYY') = to_char(v_event.date at time zone 'Asia/Jakarta', 'YYYY')
  ) then
    raise exception 'Kode event % sudah dipakai event lain pada tahun yang sama. Pilih kode lain.', v_kode;
  end if;

  -- Template hanya boleh berasal dari folder event ini, supaya panitia tidak
  -- bisa menunjuk berkas milik event lain.
  if p_template_path is not null and split_part(p_template_path, '/', 1) <> p_event_id::text then
    raise exception 'Lokasi template tidak valid';
  end if;

  -- Kode dikunci begitu ada sertifikat yang mulai dibuat, termasuk dari kosong
  -- ke terisi, supaya satu event tidak punya sertifikat bernomor dan tanpa
  -- nomor sekaligus.
  select kode_event into v_kode_lama from public.pengaturan_sertifikat where event_id = p_event_id;
  if v_kode_lama is distinct from v_kode
     and exists (select 1 from public.sertifikat where event_id = p_event_id and nomor_urut is not null) then
    raise exception 'Kode event tidak bisa diubah setelah sertifikat mulai dibuat';
  end if;

  insert into public.pengaturan_sertifikat as p (
    event_id, kode_event, template_path, posisi_x, posisi_y,
    ukuran_huruf, huruf, warna, perataan, tampilkan_nomor, diperbarui_pada
  )
  values (
    p_event_id, v_kode, p_template_path, p_posisi_x, p_posisi_y,
    p_ukuran_huruf, p_huruf, p_warna, p_perataan, coalesce(p_tampilkan_nomor, true), now()
  )
  on conflict (event_id) do update
    set kode_event      = excluded.kode_event,
        template_path   = excluded.template_path,
        posisi_x        = excluded.posisi_x,
        posisi_y        = excluded.posisi_y,
        ukuran_huruf    = excluded.ukuran_huruf,
        huruf           = excluded.huruf,
        warna           = excluded.warna,
        perataan        = excluded.perataan,
        tampilkan_nomor = excluded.tampilkan_nomor,
        diperbarui_pada = now();
end;
$$;

create or replace function public.ambil_antrean_sertifikat(p_event_id uuid, p_jumlah integer)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_event public.events%rowtype;
  v_kode  text;
  v_siap  boolean;
  v_tahun text;
  v_urut  integer;
  v_lama  integer;
  v_ids   uuid[] := '{}';
  v_baris record;
  v_hasil jsonb;
begin
  v_event := public.pastikan_pengelola_event(p_event_id);
  perform public.batasi('antrean_sertifikat', auth.uid()::text, 120, 60);

  select true, kode_event into v_siap, v_kode
    from public.pengaturan_sertifikat
   where event_id = p_event_id and template_path is not null;
  if v_siap is null then
    raise exception 'Unggah template sertifikat dan simpan pengaturannya terlebih dahulu';
  end if;

  -- Kunci baris event: penomoran berurutan tidak bisa bentrok antar-tab.
  -- "no key update" tidak menghalangi pendaftaran yang merujuk event ini.
  perform 1 from public.events where id = p_event_id for no key update;

  v_tahun := to_char(v_event.date at time zone 'Asia/Jakarta', 'YYYY');
  select coalesce(max(nomor_urut), 0) into v_urut from public.sertifikat where event_id = p_event_id;

  -- Nomor urut mengikuti urutan sinkronisasi, lalu abjad nama peserta.
  for v_baris in
    select s.id
      from public.sertifikat s
      left join public.profiles pr on pr.id = s.user_id
     where s.event_id = p_event_id
       and (s.status = 'menunggu'
            or (s.status = 'diproses' and s.diproses_pada < now() - interval '10 minutes'))
     order by s.dibuat_pada, lower(pr.name), s.id
     limit least(greatest(coalesce(p_jumlah, 10), 1), 25)
     for update of s skip locked
  loop
    select nomor_urut into v_lama from public.sertifikat where id = v_baris.id;
    if v_lama is null then
      v_urut := v_urut + 1;
    end if;

    -- Nama dari profil terbaru. Kalau kosong, pakai nama saat mendaftar.
    update public.sertifikat s
       set status        = 'diproses',
           diproses_pada = now(),
           pesan_gagal   = null,
           nama_peserta  = coalesce(
                             (select nullif(trim(p.name), '') from public.profiles p where p.id = s.user_id),
                             (select nullif(trim(r.user_name), '') from public.rsvps r
                               where r.event_id = s.event_id and r.user_id = s.user_id),
                             s.nama_peserta
                           ),
           nomor_urut    = coalesce(s.nomor_urut, v_urut),
           -- Tanpa kode event, sertifikat terbit tanpa nomor.
           nomor         = case when v_kode is null then s.nomor else coalesce(
                             s.nomor,
                             format('KH/%s/%s/%s', v_tahun, v_kode,
                                    lpad(v_urut::text, greatest(4, length(v_urut::text)), '0'))
                           ) end
     where s.id = v_baris.id;

    v_ids := v_ids || v_baris.id;
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id,
           'nama', s.nama_peserta,
           'nomor', s.nomor,
           'kodeVerifikasi', s.kode_verifikasi
         ) order by s.nomor_urut), '[]'::jsonb)
    into v_hasil
    from public.sertifikat s
   where s.id = any(v_ids);

  return v_hasil;
end;
$$;

revoke execute on function public.simpan_pengaturan_sertifikat(uuid, text, text, numeric, numeric, integer, text, text, text, boolean) from public, anon;
revoke execute on function public.ambil_antrean_sertifikat(uuid, integer) from public, anon;
grant execute on function public.simpan_pengaturan_sertifikat(uuid, text, text, numeric, numeric, integer, text, text, text, boolean) to authenticated;
grant execute on function public.ambil_antrean_sertifikat(uuid, integer) to authenticated;
