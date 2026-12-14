-- Uji hak akses sertifikat, pembatas permintaan, check-in, bayar tunai, petugas event, sertifikat tanpa nomor dan huruf arcade, check-out, serta email peserta.
--
-- Cara pakai: jalankan SETELAH migrasi 01 sampai 28, di Supabase Dashboard >
-- SQL Editor, sekaligus satu berkas. Semua data uji dibuat di dalam satu
-- transaksi yang dibatalkan di akhir (rollback), jadi database tidak berubah.
--
-- Hasil:
--   * Satu baris "Semua uji lolos"  -> semua uji lolos.
--   * Galat "GAGAL: ..."            -> uji yang disebut tidak lolos.
--
-- Pengguna disimulasikan dengan cara yang sama seperti PostgREST: role
-- authenticated atau anon plus klaim JWT, sehingga RLS dan hak EXECUTE yang
-- diuji adalah yang benar-benar berlaku untuk aplikasi.

begin;

-- ============================================================
-- Alat bantu
-- ============================================================

create function pg_temp.masuk_sebagai(p_user uuid) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  execute 'set local role authenticated';
end $$;

create function pg_temp.masuk_tamu() returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role anon';
end $$;

create function pg_temp.keluar() returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.headers', '', true);
end $$;

create function pg_temp.pastikan(p_benar boolean, p_uji text) returns void language plpgsql as $$
begin
  if p_benar is distinct from true then
    raise exception 'GAGAL: %', p_uji;
  end if;
  raise notice 'lolos: %', p_uji;
end $$;

-- Perintah harus ditolak dengan pesan yang cocok dengan pola.
create function pg_temp.pastikan_ditolak(p_sql text, p_pola text, p_uji text) returns void language plpgsql as $$
declare
  v_pesan text;
begin
  begin
    execute p_sql;
  exception when others then
    v_pesan := sqlerrm;
  end;
  if v_pesan is null then
    raise exception 'GAGAL (tidak ditolak): %', p_uji;
  end if;
  if v_pesan !~* p_pola then
    raise exception 'GAGAL (ditolak dengan pesan lain: "%"): %', v_pesan, p_uji;
  end if;
  raise notice 'lolos: %', p_uji;
end $$;

-- Jumlah baris yang terlihat. Tanpa hak baca sama sekali dihitung nol.
create function pg_temp.terlihat(p_sql text) returns bigint language plpgsql as $$
declare
  v_jumlah bigint;
begin
  execute p_sql into v_jumlah;
  return v_jumlah;
exception when insufficient_privilege then
  return 0;
end $$;

-- Jumlah baris yang berubah. Tanpa hak ubah sama sekali dihitung nol.
create function pg_temp.berubah(p_sql text) returns bigint language plpgsql as $$
declare
  v_jumlah bigint;
begin
  execute p_sql;
  get diagnostics v_jumlah = row_count;
  return v_jumlah;
exception when insufficient_privilege then
  return 0;
end $$;

-- ============================================================
-- Data uji
--
-- Panitia A menyelenggarakan event A (sudah selesai) dan C. Panitia B
-- menyelenggarakan event B. Peserta 1 hadir, peserta 2 terdaftar tapi tidak
-- hadir dan tidak membayar, peserta 3 lunas tapi tidak hadir.
-- ============================================================

insert into auth.users (id, email, aud, role) values
  ('c0000000-0000-4000-8000-000000000001', 'uji-panitia-a@contoh.invalid', 'authenticated', 'authenticated'),
  ('c0000000-0000-4000-8000-000000000002', 'uji-panitia-b@contoh.invalid', 'authenticated', 'authenticated'),
  ('c0000000-0000-4000-8000-000000000011', 'uji-peserta-1@contoh.invalid', 'authenticated', 'authenticated'),
  ('c0000000-0000-4000-8000-000000000012', 'uji-peserta-2@contoh.invalid', 'authenticated', 'authenticated'),
  ('c0000000-0000-4000-8000-000000000013', 'uji-peserta-3@contoh.invalid', 'authenticated', 'authenticated'),
  ('c0000000-0000-4000-8000-000000000099', 'uji-admin@contoh.invalid', 'authenticated', 'authenticated');

insert into public.profiles (id, name, email, role) values
  ('c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', 'uji-panitia-a@contoh.invalid', 'panitia'),
  ('c0000000-0000-4000-8000-000000000002', 'Uji Panitia B', 'uji-panitia-b@contoh.invalid', 'panitia'),
  ('c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'uji-peserta-1@contoh.invalid', 'mahasiswa'),
  ('c0000000-0000-4000-8000-000000000012', 'Uji Peserta Dua', 'uji-peserta-2@contoh.invalid', 'mahasiswa'),
  ('c0000000-0000-4000-8000-000000000013', 'Uji Peserta Tiga', 'uji-peserta-3@contoh.invalid', 'mahasiswa'),
  ('c0000000-0000-4000-8000-000000000099', 'Uji Admin', 'uji-admin@contoh.invalid', 'admin');

insert into public.events (id, title, category, date, end_date, location, status, organizer_id, organizer_name) values
  ('e0000000-0000-4000-8000-00000000000a', 'Uji Sertifikat A', 'Seminar', now() - interval '3 hours', now() - interval '1 hour',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A'),
  ('e0000000-0000-4000-8000-00000000000c', 'Uji Sertifikat C', 'Seminar', now() - interval '3 hours', now() - interval '1 hour',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A'),
  ('e0000000-0000-4000-8000-00000000000b', 'Uji Sertifikat B', 'Seminar', now() + interval '1 day', now() + interval '1 day 2 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000002', 'Uji Panitia B');

insert into public.rsvps (event_id, user_id, user_name, status, checked_in_at) values
  ('e0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'checked-in', now() - interval '2 hours'),
  ('e0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000012', 'Uji Peserta Dua', 'registered', null),
  ('e0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000013', 'Uji Peserta Tiga', 'registered', null);

insert into public.pembayaran (order_id, event_id, user_id, jumlah, status, batas_bayar, dibayar_pada) values
  ('UJI-AKSES-1', 'e0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000013', 10000, 'lunas', now(), now());

-- ============================================================
-- 0. Prasyarat
--
-- catat_hasil_sertifikat memeriksa bahwa berkas PDF benar-benar ada di
-- Storage. Pemilik fungsinya harus bisa membaca daftar berkas tanpa terhalang
-- RLS, kalau tidak semua sertifikat akan tercatat gagal.
-- ============================================================

select pg_temp.pastikan(
  (select (r.rolsuper or r.rolbypassrls)
             and has_table_privilege(r.oid, 'storage.objects', 'select')
     from pg_proc p join pg_roles r on r.oid = p.proowner
    where p.oid = 'public.catat_hasil_sertifikat(uuid, jsonb)'::regprocedure),
  'pemilik fungsi pencatat hasil bisa memeriksa berkas di Storage');

-- ============================================================
-- 1. Orang lain tidak bisa mengelola sertifikat event A
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000002');

select pg_temp.pastikan_ditolak(
  $$select public.ringkasan_sertifikat('e0000000-0000-4000-8000-00000000000a')$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa membaca ringkasan sertifikat');
select pg_temp.pastikan_ditolak(
  $$select public.sinkronkan_peserta_sertifikat('e0000000-0000-4000-8000-00000000000a')$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa menyinkronkan peserta');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', 'ABC',
      'e0000000-0000-4000-8000-00000000000a/template-x.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa mengganti template');
select pg_temp.pastikan_ditolak(
  $$select public.ambil_antrean_sertifikat('e0000000-0000-4000-8000-00000000000a', 10)$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa mengambil antrean');
select pg_temp.pastikan_ditolak(
  $$select public.terbitkan_sertifikat('e0000000-0000-4000-8000-00000000000a')$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa menerbitkan');
select pg_temp.pastikan_ditolak(
  $$select public.pastikan_pengelola_event('e0000000-0000-4000-8000-00000000000a')$$,
  'permission denied', 'fungsi pemeriksa internal tidak bisa dipanggil lewat API');

select pg_temp.pastikan(
  not public.is_organizer_of(public.event_dari_jalur('e0000000-0000-4000-8000-00000000000a/hasil/x.pdf')),
  'aturan Storage menolak panitia lain menulis ke folder event A');
select pg_temp.pastikan(
  public.event_dari_jalur('../e0000000-0000-4000-8000-00000000000a/x.pdf') is null,
  'jalur berkas yang aneh tidak dianggap folder event');

-- ============================================================
-- 2. Pembatas tidak bisa disentuh pengguna
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');

select pg_temp.pastikan_ditolak(
  $$select public.batasi('uji', 'uji', 1, 60)$$,
  'permission denied', 'fungsi pembatas tidak bisa dipanggil langsung');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.batas_permintaan') = 0,
  'tabel pembatas tidak terbaca pengguna');

-- ============================================================
-- 3. Pengaturan oleh panitia A
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');

select pg_temp.pastikan_ditolak(
  $$select public.ambil_antrean_sertifikat('e0000000-0000-4000-8000-00000000000a', 10)$$,
  'Unggah template', 'antrean menolak dibuat sebelum template disimpan');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', 'SNT',
      'e0000000-0000-4000-8000-00000000000b/template-x.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'Lokasi template tidak valid', 'template dari folder event lain ditolak');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', 'S',
      'e0000000-0000-4000-8000-00000000000a/template-x.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'Kode event harus', 'kode event satu huruf ditolak');

select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', ' snt ',
  'e0000000-0000-4000-8000-00000000000a/template-uji.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true);
select pg_temp.pastikan(
  (select kode_event from public.pengaturan_sertifikat where event_id = 'e0000000-0000-4000-8000-00000000000a') = 'SNT',
  'kode event dirapikan jadi huruf besar');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000c', 'SNT',
      'e0000000-0000-4000-8000-00000000000c/template-x.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'sudah dipakai', 'kode event yang sama di tahun yang sama ditolak');

-- ============================================================
-- 4. Sinkronisasi peserta
-- ============================================================

do $$
declare
  v jsonb;
begin
  v := public.sinkronkan_peserta_sertifikat('e0000000-0000-4000-8000-00000000000a');
  perform pg_temp.pastikan((v ->> 'total')::int = 2, 'sinkron hanya mencatat yang hadir dan yang lunas');
  perform pg_temp.pastikan((v ->> 'perluKonfirmasi')::int = 1, 'yang lunas tapi tidak hadir menunggu konfirmasi');
  perform pg_temp.pastikan((v ->> 'menunggu')::int = 1, 'yang hadir langsung masuk antrean');

  v := public.sinkronkan_peserta_sertifikat('e0000000-0000-4000-8000-00000000000a');
  perform pg_temp.pastikan((v ->> 'total')::int = 2, 'sinkron ulang tidak membuat data ganda');
end $$;

select pg_temp.pastikan(
  not exists (select 1 from public.sertifikat where user_id = 'c0000000-0000-4000-8000-000000000012'),
  'peserta yang tidak hadir dan tidak membayar tidak mendapat sertifikat');

-- Simpan id untuk langkah berikutnya.
select pg_temp.keluar();
select set_config('uji.id_p1', (select id::text from public.sertifikat
  where user_id = 'c0000000-0000-4000-8000-000000000011'), true);
select set_config('uji.id_p3', (select id::text from public.sertifikat
  where user_id = 'c0000000-0000-4000-8000-000000000013'), true);
select set_config('uji.kode_p1', (select kode_verifikasi from public.sertifikat
  where user_id = 'c0000000-0000-4000-8000-000000000011'), true);

-- ============================================================
-- 5. Yang boleh dilihat dan diubah peserta sebelum terbit
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.sertifikat') = 0,
  'sertifikat yang belum terbit tidak terlihat peserta');
select pg_temp.pastikan(
  pg_temp.berubah($$update public.sertifikat set status = 'jadi'$$) = 0,
  'peserta tidak bisa mengubah status sertifikat');
select pg_temp.pastikan_ditolak(
  $$insert into public.sertifikat (event_id, user_id, dasar)
    values ('e0000000-0000-4000-8000-00000000000a', 'c0000000-0000-4000-8000-000000000011', 'hadir')$$,
  'row-level security|permission denied', 'peserta tidak bisa membuat sertifikat sendiri');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000013');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.sertifikat') = 1,
  'peserta berbayar melihat statusnya menunggu konfirmasi panitia');
select pg_temp.pastikan_ditolak(
  $$select public.setujui_sertifikat(current_setting('uji.id_p3')::uuid)$$,
  'Hanya penyelenggara', 'peserta tidak bisa menyetujui sertifikatnya sendiri');

-- ============================================================
-- 6. Antrean, nomor, dan hasil
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');

do $$
declare
  v      jsonb;
  v_tahun text := (select to_char(date at time zone 'Asia/Jakarta', 'YYYY')
                     from public.events where id = 'e0000000-0000-4000-8000-00000000000a');
begin
  v := public.ambil_antrean_sertifikat('e0000000-0000-4000-8000-00000000000a', 25);
  perform pg_temp.pastikan(jsonb_array_length(v) = 1, 'yang menunggu konfirmasi tidak ikut antrean');
  perform pg_temp.pastikan(v -> 0 ->> 'nomor' = format('KH/%s/SNT/0001', v_tahun), 'nomor pertama KH/tahun/SNT/0001');
  perform pg_temp.pastikan(v -> 0 ->> 'nama' = 'Uji Peserta Satu', 'nama diambil dari profil');

  -- Browser melaporkan berhasil, tetapi berkasnya tidak ada di Storage.
  perform public.catat_hasil_sertifikat('e0000000-0000-4000-8000-00000000000a',
    jsonb_build_array(jsonb_build_object('id', current_setting('uji.id_p1'), 'berhasil', true)));
  perform pg_temp.pastikan(
    (select status from public.sertifikat where id = current_setting('uji.id_p1')::uuid) = 'gagal',
    'laporan berhasil tanpa berkas di Storage tetap dianggap gagal');

  perform pg_temp.pastikan(
    public.ulangi_sertifikat_gagal('e0000000-0000-4000-8000-00000000000a') = 1,
    'Coba Lagi hanya mengulang yang gagal');
  perform public.setujui_sertifikat(current_setting('uji.id_p3')::uuid);

  v := public.ambil_antrean_sertifikat('e0000000-0000-4000-8000-00000000000a', 25);
  perform pg_temp.pastikan(jsonb_array_length(v) = 2, 'setelah disetujui, peserta berbayar ikut antrean');
  perform pg_temp.pastikan(
    (select nomor from public.sertifikat where id = current_setting('uji.id_p1')::uuid) = format('KH/%s/SNT/0001', v_tahun),
    'nomor tidak berubah saat sertifikat dibuat ulang');
  perform pg_temp.pastikan(
    (select nomor from public.sertifikat where id = current_setting('uji.id_p3')::uuid) = format('KH/%s/SNT/0002', v_tahun),
    'peserta berikutnya mendapat nomor 0002');
end $$;

select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', 'XYZ',
      'e0000000-0000-4000-8000-00000000000a/template-uji.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'tidak bisa diubah', 'kode event terkunci setelah nomor dibuat');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', '',
      'e0000000-0000-4000-8000-00000000000a/template-uji.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'tidak bisa diubah', 'kode event tidak bisa dikosongkan setelah nomor dibuat');
select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000a', 'SNT',
  'e0000000-0000-4000-8000-00000000000a/template-uji.pdf', 40, 50, 28, 'Times-Bold', '#003366', 'kiri', false);
select pg_temp.pastikan(true, 'posisi nama tetap bisa diubah setelah nomor dibuat');

-- Anggap PDF-nya sudah terunggah. Berkas Storage sungguhan diuji manual,
-- karena tabel storage tidak boleh diisi langsung lewat SQL.
select pg_temp.keluar();
update public.sertifikat
   set status = 'jadi', selesai_pada = now(),
       file_path = event_id::text || '/hasil/' || id::text || '.pdf'
 where event_id = 'e0000000-0000-4000-8000-00000000000a';

-- ============================================================
-- 7. Terbit
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  public.terbitkan_sertifikat('e0000000-0000-4000-8000-00000000000a') = 2, 'dua sertifikat diterbitkan');
select pg_temp.pastikan(
  public.terbitkan_sertifikat('e0000000-0000-4000-8000-00000000000a') = 0, 'Terbitkan ulang tidak mengirim dua kali');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.sertifikat') = 1,
  'peserta melihat sertifikatnya sendiri setelah terbit');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.sertifikat where user_id = 'c0000000-0000-4000-8000-000000000013'$$) = 0,
  'peserta tidak melihat sertifikat peserta lain');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.pengaturan_sertifikat') = 0,
  'peserta tidak melihat pengaturan dan lokasi template');
-- Ekspresi yang sama dengan aturan baca Storage.
select pg_temp.pastikan(
  exists (select 1 from public.sertifikat s
           where s.file_path = 'e0000000-0000-4000-8000-00000000000a/hasil/' || current_setting('uji.id_p1') || '.pdf'
             and s.user_id = auth.uid() and s.diterbitkan_pada is not null),
  'aturan Storage mengizinkan peserta mengunduh berkasnya sendiri');
select pg_temp.pastikan(
  not exists (select 1 from public.sertifikat s
               where s.file_path = 'e0000000-0000-4000-8000-00000000000a/hasil/' || current_setting('uji.id_p3') || '.pdf'
                 and s.user_id = auth.uid() and s.diterbitkan_pada is not null),
  'aturan Storage menolak peserta mengunduh berkas peserta lain');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.sertifikat') = 0,
  'peserta yang tidak hadir tidak punya sertifikat');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000099');
select pg_temp.pastikan(
  (public.ringkasan_sertifikat('e0000000-0000-4000-8000-00000000000a') ->> 'diterbitkan')::int = 2,
  'admin bisa memantau sertifikat event mana pun');

select pg_temp.keluar();
select pg_temp.pastikan(
  (select count(*) from public.notifications
    where user_id = 'c0000000-0000-4000-8000-000000000011' and message like 'Sertifikat%sudah terbit%') = 1,
  'peserta menerima tepat satu notifikasi');

-- ============================================================
-- 8. Verifikasi publik tanpa login
-- ============================================================

select pg_temp.masuk_tamu();

do $$
declare
  v jsonb;
begin
  v := public.verifikasi_sertifikat(current_setting('uji.kode_p1'));
  perform pg_temp.pastikan(v ->> 'hasil' = 'sah', 'kode sertifikat yang terbit dinyatakan sah');
  perform pg_temp.pastikan(v ->> 'nomor' like 'KH/%/SNT/0001', 'hasil verifikasi menyebut nomor sertifikat');
  perform pg_temp.pastikan(
    public.verifikasi_sertifikat(repeat('0', 32)) ->> 'hasil' = 'tidak_ditemukan', 'kode acak tidak ditemukan');
  perform pg_temp.pastikan(
    public.verifikasi_sertifikat('bukan-kode') ->> 'hasil' = 'format_salah', 'kode rusak dinyatakan format salah');
end $$;

select pg_temp.pastikan_ditolak(
  $$select public.ringkasan_sertifikat('e0000000-0000-4000-8000-00000000000a')$$,
  'permission denied', 'tamu tidak bisa memanggil fungsi panitia');
select pg_temp.pastikan(
  pg_temp.terlihat('select count(*) from public.sertifikat') = 0,
  'tamu tidak bisa membaca tabel sertifikat');

-- Batas 30 pemeriksaan per menit per alamat IP.
select set_config('request.headers', '{"cf-connecting-ip":"203.0.113.7"}', true);
do $$
declare
  i integer;
begin
  for i in 1..30 loop
    perform pg_temp.pastikan(
      public.verifikasi_sertifikat(current_setting('uji.kode_p1')) ->> 'hasil' = 'sah',
      format('pemeriksaan ke-%s masih dilayani', i));
  end loop;
  perform pg_temp.pastikan(
    public.verifikasi_sertifikat(current_setting('uji.kode_p1')) ->> 'hasil' = 'terlalu_sering',
    'pemeriksaan ke-31 dalam semenit ditolak');
end $$;

select set_config('request.headers', '{"cf-connecting-ip":"203.0.113.8"}', true);
select pg_temp.pastikan(
  public.verifikasi_sertifikat(current_setting('uji.kode_p1')) ->> 'hasil' = 'sah',
  'alamat IP lain tidak ikut terkena batas');

-- ============================================================
-- 9. Batas aksi panitia
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');

do $$
declare
  v_ke    integer := 0;
  v_pesan text;
begin
  -- Terbitkan sudah dipanggil dua kali di bagian 7. Batasnya 10 per menit.
  while v_ke < 20 loop
    v_ke := v_ke + 1;
    begin
      perform public.terbitkan_sertifikat('e0000000-0000-4000-8000-00000000000a');
    exception when others then
      v_pesan := sqlerrm;
      exit;
    end;
  end loop;
  perform pg_temp.pastikan(v_pesan like 'Terlalu banyak permintaan%', 'Terbitkan dibatasi 10 kali per menit');
  perform pg_temp.pastikan(v_ke = 9, 'batas berlaku tepat pada permintaan ke-11');
end $$;

select pg_temp.keluar();

-- ============================================================
-- 10. Check-in
--
-- Event D sedang berlangsung, event E baru mulai besok, dan event F sudah
-- selesai 3 jam lalu. Ketiganya milik panitia A. Di event D, peserta 1 dan 2
-- terdaftar, peserta 3 di daftar tunggu.
-- ============================================================

insert into public.events (id, title, category, date, end_date, location, status, organizer_id, organizer_name) values
  ('e0000000-0000-4000-8000-00000000000d', 'Uji Check-in D', 'Seminar', now() - interval '30 minutes', now() + interval '1 hour',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A'),
  ('e0000000-0000-4000-8000-00000000000e', 'Uji Check-in E', 'Seminar', now() + interval '1 day', now() + interval '1 day 2 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A'),
  ('e0000000-0000-4000-8000-00000000000f', 'Uji Check-in F', 'Seminar', now() - interval '6 hours', now() - interval '3 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A');

insert into public.rsvps (event_id, user_id, user_name, status) values
  ('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'registered'),
  ('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000012', 'Uji Peserta Dua', 'registered'),
  ('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000013', 'Uji Peserta Tiga', 'waitlist'),
  ('e0000000-0000-4000-8000-00000000000e', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'registered'),
  ('e0000000-0000-4000-8000-00000000000f', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'registered'),
  ('e0000000-0000-4000-8000-00000000000f', 'c0000000-0000-4000-8000-000000000012', 'Uji Peserta Dua', 'registered');

select set_config('uji.kode_d1', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-00000000000d' and user_id = 'c0000000-0000-4000-8000-000000000011'), true);
select set_config('uji.kode_d2', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-00000000000d' and user_id = 'c0000000-0000-4000-8000-000000000012'), true);
select set_config('uji.kode_e1', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-00000000000e' and user_id = 'c0000000-0000-4000-8000-000000000011'), true);
select set_config('uji.kode_f1', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-00000000000f' and user_id = 'c0000000-0000-4000-8000-000000000011'), true);

select pg_temp.pastikan(
  (select bool_and(kode_tiket ~ '^[2-9A-HJKMNP-Z]{8}$') from public.rsvps),
  'setiap pendaftaran otomatis punya kode tiket 8 karakter tanpa huruf yang mudah tertukar');
select pg_temp.pastikan(
  (select count(*) = count(distinct kode_tiket) from public.rsvps),
  'kode tiket tidak ada yang kembar');
select pg_temp.pastikan(
  public.normalisasi_kode_tiket('kh 7f3k-9q2m') = '7F3K9Q2M'
    and public.normalisasi_kode_tiket('KH-7F3K-9Q2M') = '7F3K9Q2M'
    and public.normalisasi_kode_tiket('KH7F3K9Q') = 'KH7F3K9Q',
  'kode dikenali dalam bentuk cetak, huruf kecil, dan tanpa awalan');
select pg_temp.pastikan(
  public.normalisasi_kode_tiket('e0000000-0000-4000-8000-00000000000d_c0000000-0000-4000-8000-000000000011') is null
    and public.normalisasi_kode_tiket('7F3K9Q2O') is null,
  'QR lama dan huruf di luar abjad tidak dikenali sebagai kode tiket');

-- Orang lain.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000002');
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d', %L)$$, current_setting('uji.kode_d1')),
  'Hanya penyelenggara', 'panitia lain tidak bisa memindai tiket event D');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_manual('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000011')$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa check-in manual di event D');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d', %L)$$, current_setting('uji.kode_d1')),
  'Hanya penyelenggara', 'peserta tidak bisa check-in dirinya sendiri');
select pg_temp.pastikan(
  pg_temp.berubah($$update public.rsvps set status = 'checked-in' where user_id = auth.uid()$$) = 0,
  'peserta tidak bisa mengubah status pendaftarannya lewat tabel');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.rsvps where event_id = 'e0000000-0000-4000-8000-00000000000d'$$) = 1,
  'peserta hanya bisa membaca kode tiketnya sendiri');
select pg_temp.pastikan_ditolak(
  $$select public.catat_check_in('e0000000-0000-4000-8000-00000000000d', auth.uid(), 'qr')$$,
  'permission denied', 'fungsi inti check-in tidak bisa dipanggil langsung');
select pg_temp.pastikan_ditolak(
  $$select public.buat_kode_tiket()$$,
  'permission denied', 'pembuat kode tiket tidak bisa dipanggil langsung');

select pg_temp.masuk_tamu();
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d', %L)$$, current_setting('uji.kode_d1')),
  'permission denied', 'tamu tidak bisa memanggil check-in');

-- Panitia A di event D yang sedang berlangsung.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');

do $$
declare
  v      jsonb;
  v_d1   text := current_setting('uji.kode_d1');
  v_d2   text := current_setting('uji.kode_d2');
begin
  v := public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d',
         'KH-' || left(v_d1, 4) || '-' || right(v_d1, 4));
  perform pg_temp.pastikan(v ->> 'hasil' = 'baru', 'pindai QR pertama tercatat sebagai check-in baru');
  perform pg_temp.pastikan(v -> 'peserta' ->> 'status' = 'checked-in', 'status peserta menjadi hadir');
  perform pg_temp.pastikan(v -> 'peserta' ->> 'metode_check_in' = 'qr', 'cara check-in tercatat pindai QR');

  v := public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d', v_d1, 'kode');
  perform pg_temp.pastikan(v ->> 'hasil' = 'ulang', 'tiket yang dipakai lagi dikenali sebagai pindai ulang');
  perform pg_temp.pastikan(v -> 'peserta' ->> 'metode_check_in' = 'qr', 'pindai ulang tidak menimpa catatan pertama');

  v := public.check_in_manual('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000011');
  perform pg_temp.pastikan(v ->> 'hasil' = 'ulang', 'check-in manual untuk peserta yang sudah hadir juga dikenali');

  v := public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d',
         lower('kh ' || left(v_d2, 4) || '-' || right(v_d2, 4)), 'kode');
  perform pg_temp.pastikan(v ->> 'hasil' = 'baru', 'kode yang diketik huruf kecil dan bertanda hubung diterima');
  perform pg_temp.pastikan(v -> 'peserta' ->> 'metode_check_in' = 'kode', 'cara check-in tercatat ketik kode');
end $$;

select pg_temp.pastikan_ditolak(
  $$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d',
      'e0000000-0000-4000-8000-00000000000d_c0000000-0000-4000-8000-000000000012')$$,
  'Kode tiket tidak dikenali', 'QR lama berisi id event dan id pengguna tidak diterima lagi');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d', 'bukan kode')$$,
  'Kode tiket tidak dikenali', 'teks sembarang ditolak');
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000d', %L)$$, current_setting('uji.kode_f1')),
  'untuk event lain', 'tiket event lain ditolak');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_manual('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000013')$$,
  'daftar tunggu', 'peserta daftar tunggu belum bisa check-in');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_manual('e0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-000000000099')$$,
  'tidak terdaftar', 'orang yang tidak mendaftar tidak bisa di-check-in');

-- Jendela waktu.
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000e', %L)$$, current_setting('uji.kode_e1')),
  'baru dibuka 2 jam sebelum', 'pindai sebelum jendela check-in dibuka ditolak');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_manual('e0000000-0000-4000-8000-00000000000e', 'c0000000-0000-4000-8000-000000000011')$$,
  'baru dibuka 2 jam sebelum', 'check-in manual sebelum jendela dibuka juga ditolak');
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-00000000000f', %L)$$, current_setting('uji.kode_f1')),
  'Pindai tiket sudah ditutup', 'pindai lebih dari 1 jam setelah acara selesai ditolak');
select pg_temp.pastikan(
  public.check_in_manual('e0000000-0000-4000-8000-00000000000f', 'c0000000-0000-4000-8000-000000000011')
    -> 'peserta' ->> 'metode_check_in' = 'manual',
  'check-in manual tetap bisa setelah acara selesai');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000099');
select pg_temp.pastikan(
  public.check_in_manual('e0000000-0000-4000-8000-00000000000f', 'c0000000-0000-4000-8000-000000000012') ->> 'hasil' = 'baru',
  'admin bisa check-in manual di event mana pun');

select pg_temp.keluar();
select pg_temp.pastikan(
  (select count(*) from public.rsvps
    where event_id = 'e0000000-0000-4000-8000-00000000000d' and status = 'checked-in') = 2,
  'di event D tepat dua peserta tercatat hadir');

-- Pembatalan oleh peserta.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan_ditolak(
  $$select public.cancel_rsvp('e0000000-0000-4000-8000-00000000000d')$$,
  'sudah tercatat hadir', 'peserta yang sudah check-in tidak bisa membatalkan pendaftaran');
select pg_temp.pastikan_ditolak(
  $$select public.cancel_rsvp('e0000000-0000-4000-8000-00000000000f')$$,
  'sudah selesai', 'pendaftaran event yang sudah selesai tidak bisa dibatalkan');
select public.cancel_rsvp('e0000000-0000-4000-8000-00000000000e');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.rsvps where event_id = 'e0000000-0000-4000-8000-00000000000e'$$) = 0,
  'pendaftaran event yang belum mulai tetap bisa dibatalkan');

select pg_temp.keluar();
select pg_temp.pastikan(
  (select count(*) from public.rsvps
    where event_id = 'e0000000-0000-4000-8000-00000000000d' and status = 'checked-in') = 2,
  'penolakan pembatalan tidak menghapus catatan hadir');

-- ============================================================
-- 11. Bayar tunai (migrasi 22)
--
-- Event G milik panitia A, harga Rp 25.000, kuota 2 kursi. Event H milik
-- panitia A tanpa batas kuota, untuk uji pembatalan dan kode kedaluwarsa.
-- ============================================================

insert into public.events (id, title, category, date, end_date, location, status, organizer_id, organizer_name, harga, capacity) values
  ('e0000000-0000-4000-8000-000000000071', 'Uji Tunai G', 'Seminar', now() + interval '1 day', now() + interval '1 day 2 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', 25000, 2),
  ('e0000000-0000-4000-8000-000000000072', 'Uji Tunai H', 'Seminar', now() + interval '1 day', now() + interval '1 day 2 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', 10000, null);

select pg_temp.pastikan(
  public.normalisasi_kode_bayar('tn 7f3k-9q2m') = '7F3K9Q2M'
    and public.normalisasi_kode_bayar('TN-7F3K-9Q2M') = '7F3K9Q2M'
    and public.normalisasi_kode_bayar('KH-7F3K-9Q2M') is null,
  'kode bayar dikenali dengan awalan TN, sedangkan kode tiket KH ditolak');

select pg_temp.masuk_tamu();
select pg_temp.pastikan_ditolak(
  $$select public.pesan_bayar_tunai('e0000000-0000-4000-8000-000000000071')$$,
  'permission denied', 'tamu tidak bisa memesan kode bayar tunai');

-- Jalur A, sisi peserta.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select set_config('uji.tunai_g1',
  public.pesan_bayar_tunai('e0000000-0000-4000-8000-000000000071') ->> 'kodeBayar', true);
select pg_temp.pastikan(
  public.pesan_bayar_tunai('e0000000-0000-4000-8000-000000000071') ->> 'kodeBayar' = current_setting('uji.tunai_g1'),
  'memesan lagi mengembalikan kode yang sama, tidak menahan kursi kedua');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.pembayaran
    where event_id = 'e0000000-0000-4000-8000-000000000071' and jumlah = 25000 and status = 'menunggu'$$) = 1,
  'nominal kode bayar diambil dari harga event');
select pg_temp.pastikan(
  public.kursi_ditahan('e0000000-0000-4000-8000-000000000071') = 1,
  'kode bayar tunai menahan satu kursi');
select pg_temp.pastikan_ditolak(
  format($$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000071', %L)$$, current_setting('uji.tunai_g1')),
  'Hanya penyelenggara', 'peserta tidak bisa menerima pembayaran tunainya sendiri');
select pg_temp.pastikan(
  pg_temp.berubah($$update public.pembayaran set status = 'lunas' where user_id = auth.uid()$$) = 0,
  'peserta tidak bisa menandai tagihan tunainya lunas lewat tabel');
select pg_temp.pastikan_ditolak(
  $$select public.lunaskan_tunai('x', auth.uid())$$,
  'permission denied', 'fungsi inti pelunasan tunai tidak bisa dipanggil langsung');
select pg_temp.pastikan_ditolak(
  $$select public.rekap_bayar_tunai('e0000000-0000-4000-8000-000000000071')$$,
  'Hanya penyelenggara', 'peserta tidak bisa membaca rekap setoran');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.pembayaran
    where event_id = 'e0000000-0000-4000-8000-000000000071'$$) = 0,
  'peserta lain tidak bisa melihat kode bayar orang lain');

-- Pembayaran online ditolak selama kode tunai masih berlaku.
select pg_temp.keluar();
select pg_temp.pastikan_ditolak(
  $$select public.siapkan_pembayaran('e0000000-0000-4000-8000-000000000071',
      'c0000000-0000-4000-8000-000000000011', 'KH-UJI-TUNAI')$$,
  'sudah memilih bayar tunai', 'tagihan QRIS tidak dibuat selama kode tunai masih berlaku');

-- Panitia lain.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000002');
select pg_temp.pastikan_ditolak(
  format($$select public.cek_kode_bayar('e0000000-0000-4000-8000-000000000071', %L)$$, current_setting('uji.tunai_g1')),
  'Hanya penyelenggara', 'panitia lain tidak bisa memeriksa kode bayar event G');
select pg_temp.pastikan_ditolak(
  format($$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000071', %L)$$, current_setting('uji.tunai_g1')),
  'Hanya penyelenggara', 'panitia lain tidak bisa menerima kode bayar event G');

-- Jalur A, sisi panitia A.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  public.cek_kode_bayar('e0000000-0000-4000-8000-000000000071', current_setting('uji.tunai_g1')) ->> 'nama' = 'Uji Peserta Satu',
  'panitia melihat nama pemilik kode sebelum menerima uang');
select pg_temp.pastikan_ditolak(
  format($$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000072', %L)$$, current_setting('uji.tunai_g1')),
  'untuk event lain', 'kode bayar event G ditolak di event H');
select pg_temp.pastikan_ditolak(
  $$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000071', 'KH-7F3K-9Q2M')$$,
  'tidak dikenali', 'kode tiket tidak bisa dipakai sebagai kode bayar');

do $$
declare
  v jsonb;
  k text := current_setting('uji.tunai_g1');
begin
  v := public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000071',
         lower('tn ' || left(k, 4) || '-' || right(k, 4)));
  perform pg_temp.pastikan(v ->> 'nama' = 'Uji Peserta Satu', 'kode bayar yang diketik huruf kecil diterima');
  perform pg_temp.pastikan((v ->> 'jumlah')::int = 25000, 'nominal yang diterima sama dengan harga event');
  perform pg_temp.pastikan(v ->> 'kodeTiket' ~ '^[2-9A-HJKMNP-Z]{8}$', 'tiket langsung terbit setelah uang diterima');
end $$;

select pg_temp.pastikan_ditolak(
  format($$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000071', %L)$$, current_setting('uji.tunai_g1')),
  'sudah dibayar', 'kode yang sudah dibayar tidak bisa diterima dua kali');

-- Jalur B: peserta 2 datang langsung tanpa kode.
select pg_temp.pastikan_ditolak(
  $$select public.cari_peserta_tunai('e0000000-0000-4000-8000-000000000071', 'tidak-ada@contoh.invalid')$$,
  'Belum ada akun', 'email yang belum punya akun dijelaskan ke panitia');
select pg_temp.pastikan(
  public.cari_peserta_tunai('e0000000-0000-4000-8000-000000000071', '  UJI-PESERTA-2@contoh.invalid ') ->> 'nama' = 'Uji Peserta Dua',
  'akun dicari dari email tanpa peduli huruf besar dan spasi');
select pg_temp.pastikan(
  public.daftarkan_bayar_tunai('e0000000-0000-4000-8000-000000000071', 'c0000000-0000-4000-8000-000000000012') ->> 'nama' = 'Uji Peserta Dua',
  'panitia bisa mendaftarkan peserta yang membayar tunai di tempat');
select pg_temp.pastikan_ditolak(
  $$select public.daftarkan_bayar_tunai('e0000000-0000-4000-8000-000000000071', 'c0000000-0000-4000-8000-000000000012')$$,
  'sudah terdaftar', 'peserta yang sudah terdaftar tidak bisa didaftarkan lagi');
select pg_temp.pastikan_ditolak(
  $$select public.daftarkan_bayar_tunai('e0000000-0000-4000-8000-000000000071', 'c0000000-0000-4000-8000-000000000013')$$,
  'Kuota event ini sudah habis', 'kuota tetap dijaga untuk penjualan di tempat');

do $$
declare
  v jsonb := public.rekap_bayar_tunai('e0000000-0000-4000-8000-000000000071');
begin
  perform pg_temp.pastikan(jsonb_array_length(v) = 2, 'rekap setoran memuat dua pembayaran tunai');
  perform pg_temp.pastikan(
    (select sum((x ->> 'jumlah')::int) from jsonb_array_elements(v) x) = 50000,
    'total setoran sama dengan dua kali harga tiket');
  perform pg_temp.pastikan(
    (select bool_and(x ->> 'penerima' = 'Uji Panitia A') from jsonb_array_elements(v) x),
    'setiap pembayaran tunai mencatat nama penerima uangnya');
  perform pg_temp.pastikan(
    (select count(distinct x ->> 'jalur') from jsonb_array_elements(v) x) = 2,
    'rekap membedakan pembayaran lewat kode dan daftar langsung');
end $$;

-- Peserta yang sudah lunas tidak bisa membatalkan sendiri.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan_ditolak(
  $$select public.cancel_rsvp('e0000000-0000-4000-8000-000000000071')$$,
  'sudah lunas', 'pendaftaran hasil bayar tunai tidak bisa dibatalkan peserta');

-- Event H: kuota habis tidak berlaku, jadi tersisa pembatalan dan kedaluwarsa.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000013');
select set_config('uji.tunai_h3',
  public.pesan_bayar_tunai('e0000000-0000-4000-8000-000000000072') ->> 'kodeBayar', true);
select public.batalkan_bayar_tunai('e0000000-0000-4000-8000-000000000072');
select pg_temp.pastikan(
  public.kursi_ditahan('e0000000-0000-4000-8000-000000000072') = 0,
  'membatalkan kode bayar melepas kursinya');
select set_config('uji.tunai_h3b',
  public.pesan_bayar_tunai('e0000000-0000-4000-8000-000000000072') ->> 'kodeBayar', true);
select pg_temp.pastikan(
  current_setting('uji.tunai_h3b') <> current_setting('uji.tunai_h3'),
  'setelah dibatalkan, peserta mendapat kode baru');

select pg_temp.keluar();
update public.pembayaran set batas_bayar = now() - interval '1 minute'
 where kode_bayar = current_setting('uji.tunai_h3b');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan_ditolak(
  format($$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000072', %L)$$, current_setting('uji.tunai_h3')),
  'dibatalkan atau kedaluwarsa', 'kode yang sudah dibatalkan tidak bisa diterima');
select pg_temp.pastikan_ditolak(
  format($$select public.terima_bayar_tunai('e0000000-0000-4000-8000-000000000072', %L)$$, current_setting('uji.tunai_h3b')),
  'dibatalkan atau kedaluwarsa', 'kode yang sudah lewat batas waktunya tidak bisa diterima');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000099');
select pg_temp.pastikan(
  public.daftarkan_bayar_tunai('e0000000-0000-4000-8000-000000000072', 'c0000000-0000-4000-8000-000000000013') ->> 'nama' = 'Uji Peserta Tiga',
  'admin bisa menerima pembayaran tunai di event mana pun, dan kode yang kedaluwarsa tidak menghalangi');

select pg_temp.keluar();
select pg_temp.pastikan(
  (select count(*) from public.pembayaran
    where event_id = 'e0000000-0000-4000-8000-000000000072' and status = 'lunas'
      and diterima_oleh = 'c0000000-0000-4000-8000-000000000099') = 1,
  'penerima uang di event H tercatat atas nama admin');

-- Membatalkan penerimaan yang keliru.
select set_config('uji.order_g2', (select order_id from public.pembayaran
  where event_id = 'e0000000-0000-4000-8000-000000000071'
    and user_id = 'c0000000-0000-4000-8000-000000000012' and status = 'lunas'), true);

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan_ditolak(
  format($$select public.batalkan_terima_tunai(%L, 'Uang belum diserahkan peserta')$$, current_setting('uji.order_g2')),
  'Hanya admin', 'panitia tidak bisa membatalkan uang yang sudah ia terima');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000099');
select pg_temp.pastikan_ditolak(
  format($$select public.batalkan_terima_tunai(%L, 'salah')$$, current_setting('uji.order_g2')),
  'minimal 10 karakter', 'pembatalan wajib disertai alasan');
select public.batalkan_terima_tunai(current_setting('uji.order_g2'), 'Uang belum diserahkan peserta');
select pg_temp.pastikan_ditolak(
  format($$select public.batalkan_terima_tunai(%L, 'Uang belum diserahkan peserta')$$, current_setting('uji.order_g2')),
  'belum lunas atau sudah dibatalkan', 'pembayaran yang sama tidak bisa dibatalkan dua kali');

select pg_temp.keluar();
select pg_temp.pastikan(
  (select status = 'gagal' and alasan_batal is not null
          and dibatalkan_oleh = 'c0000000-0000-4000-8000-000000000099'
     from public.pembayaran where order_id = current_setting('uji.order_g2')),
  'pembayaran yang dibatalkan tetap tercatat beserta alasan dan pembatalnya');
select pg_temp.pastikan(
  not exists (select 1 from public.rsvps
    where event_id = 'e0000000-0000-4000-8000-000000000071' and user_id = 'c0000000-0000-4000-8000-000000000012'),
  'tiket peserta dicabut setelah pembayarannya dibatalkan');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  jsonb_array_length(public.rekap_bayar_tunai('e0000000-0000-4000-8000-000000000071')) = 1,
  'pembayaran yang dibatalkan tidak dihitung di rekap setoran');
select pg_temp.keluar();

-- ============================================================
-- 12. Petugas event (migrasi 23)
--
-- Event P sedang berlangsung, berbayar Rp 15.000, milik panitia A. Event Q
-- milik panitia A dan sudah selesai 3 jam lalu. Event R milik panitia B dan
-- sedang berlangsung. Peserta 2 dijadikan petugas di P oleh panitia A, dan
-- (lewat data uji) pernah menjadi petugas di Q.
-- ============================================================

insert into public.events (id, title, category, date, end_date, location, status, organizer_id, organizer_name, harga) values
  ('e0000000-0000-4000-8000-000000000081', 'Uji Petugas P', 'Seminar', now() - interval '30 minutes', now() + interval '1 hour',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', 15000),
  ('e0000000-0000-4000-8000-000000000082', 'Uji Petugas Q', 'Seminar', now() - interval '6 hours', now() - interval '3 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', 0),
  ('e0000000-0000-4000-8000-000000000083', 'Uji Petugas R', 'Seminar', now() - interval '30 minutes', now() + interval '1 hour',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000002', 'Uji Panitia B', 0);

insert into public.rsvps (event_id, user_id, user_name, status) values
  ('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'registered'),
  ('e0000000-0000-4000-8000-000000000082', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'registered'),
  ('e0000000-0000-4000-8000-000000000083', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'registered');

insert into public.petugas_event (event_id, user_id, tugas_check_in, tugas_kasir) values
  ('e0000000-0000-4000-8000-000000000082', 'c0000000-0000-4000-8000-000000000012', true, false);

select set_config('uji.kode_p1', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-000000000081' and user_id = 'c0000000-0000-4000-8000-000000000011'), true);
select set_config('uji.kode_r1', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-000000000083' and user_id = 'c0000000-0000-4000-8000-000000000011'), true);

-- Yang tidak berhak mengatur petugas.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000002');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'uji-peserta-2@contoh.invalid', true, false)$$,
  'mengatur petugas', 'panitia lain tidak bisa menambah petugas di event P');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'uji-peserta-2@contoh.invalid', true, true)$$,
  'mengatur petugas', 'peserta tidak bisa menjadikan dirinya petugas');
select pg_temp.pastikan_ditolak(
  $$insert into public.petugas_event (event_id, user_id) values
      ('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000012')$$,
  'permission denied', 'tabel petugas tidak bisa ditulis langsung');

select pg_temp.masuk_tamu();
select pg_temp.pastikan_ditolak(
  $$select public.tugas_petugas_saya()$$,
  'permission denied', 'tamu tidak bisa membaca daftar tugas');

-- Panitia A menambahkan petugas.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'uji-panitia-a@contoh.invalid', true, false)$$,
  'tanpa menjadi petugas', 'penyelenggara tidak perlu menjadi petugas di event-nya sendiri');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'tidak-ada@contoh.invalid', true, false)$$,
  'Belum ada akun', 'email yang belum punya akun ditolak');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'uji-peserta-2@contoh.invalid', false, false)$$,
  'minimal satu tugas', 'petugas harus punya minimal satu tugas');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_petugas('e0000000-0000-4000-8000-000000000082', 'uji-peserta-2@contoh.invalid', true, false)$$,
  'sudah selesai', 'petugas tidak bisa ditambahkan ke event yang sudah selesai');
select pg_temp.pastikan(
  (public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'UJI-Peserta-2@contoh.invalid', true, false) ->> 'baru')::boolean,
  'penyelenggara menambah petugas check-in lewat email, tanpa peduli huruf besar');
select pg_temp.pastikan(
  jsonb_array_length(public.daftar_petugas('e0000000-0000-4000-8000-000000000081')) = 1,
  'penyelenggara melihat daftar petugas event-nya');

select pg_temp.keluar();
select pg_temp.pastikan(
  exists (select 1 from public.notifications
    where user_id = 'c0000000-0000-4000-8000-000000000012'
      and event_id = 'e0000000-0000-4000-8000-000000000081'
      and message like '%petugas check-in peserta%'),
  'petugas mendapat notifikasi saat ditambahkan');
select pg_temp.pastikan(
  (select role from public.profiles where id = 'c0000000-0000-4000-8000-000000000012') = 'mahasiswa',
  'peran petugas di aplikasi tidak berubah');

-- Peserta 2 sebagai petugas check-in di P.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.rsvps where event_id = 'e0000000-0000-4000-8000-000000000081'$$) = 1,
  'petugas check-in bisa membaca daftar peserta event tugasnya');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.rsvps where event_id = 'e0000000-0000-4000-8000-000000000083'$$) = 0,
  'petugas tidak bisa membaca daftar peserta event lain');
select pg_temp.pastikan(
  public.check_in_rsvp('e0000000-0000-4000-8000-000000000081', current_setting('uji.kode_p1')) ->> 'hasil' = 'baru',
  'petugas check-in bisa memindai tiket di event tugasnya');
select pg_temp.pastikan_ditolak(
  format($$select public.check_in_rsvp('e0000000-0000-4000-8000-000000000083', %L)$$, current_setting('uji.kode_r1')),
  'Hanya penyelenggara, petugas', 'petugas tidak bisa memindai tiket event lain');
select pg_temp.pastikan_ditolak(
  $$select public.cari_peserta_tunai('e0000000-0000-4000-8000-000000000081', 'uji-peserta-3@contoh.invalid')$$,
  'petugas kasir', 'petugas check-in tidak bisa menerima uang tunai');
select pg_temp.pastikan(
  pg_temp.berubah($$update public.events set title = 'Diubah petugas' where id = 'e0000000-0000-4000-8000-000000000081'$$) = 0,
  'petugas tidak bisa mengubah event');
select pg_temp.pastikan_ditolak(
  $$select public.daftar_petugas('e0000000-0000-4000-8000-000000000081')$$,
  'mengatur petugas', 'petugas tidak bisa melihat atau mengatur petugas lain');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_manual('e0000000-0000-4000-8000-000000000082', 'c0000000-0000-4000-8000-000000000011')$$,
  'Hanya penyelenggara, petugas', 'tugas petugas berakhir 1 jam setelah acara selesai');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.rsvps where event_id = 'e0000000-0000-4000-8000-000000000082'$$) = 0,
  'daftar peserta event yang sudah lewat tidak terbaca lagi oleh petugasnya');
select pg_temp.pastikan(
  (select jsonb_agg(t ->> 'eventId') from jsonb_array_elements(public.tugas_petugas_saya()) t)
    = '["e0000000-0000-4000-8000-000000000081"]'::jsonb,
  'daftar tugas hanya berisi event yang masih berjalan');

select pg_temp.keluar();
select pg_temp.pastikan(
  (select check_in_oleh from public.rsvps
    where event_id = 'e0000000-0000-4000-8000-000000000081'
      and user_id = 'c0000000-0000-4000-8000-000000000011') = 'c0000000-0000-4000-8000-000000000012',
  'check-in tercatat atas nama petugas yang memindai');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000013');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.petugas_event where event_id = 'e0000000-0000-4000-8000-000000000081'$$) = 0,
  'peserta lain tidak bisa melihat siapa petugas event');

-- Peserta 2 diberi tugas kasir juga.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  not (public.simpan_petugas('e0000000-0000-4000-8000-000000000081', 'uji-peserta-2@contoh.invalid', true, true) ->> 'baru')::boolean,
  'menyimpan petugas yang sudah ada mengubah tugasnya, bukan menambah baris');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select public.daftarkan_bayar_tunai('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000013');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select public.daftarkan_bayar_tunai('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000002');
select pg_temp.pastikan(
  jsonb_array_length(public.rekap_bayar_tunai('e0000000-0000-4000-8000-000000000081')) = 2,
  'penyelenggara melihat semua uang tunai di event-nya');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan(
  (select jsonb_agg(b ->> 'penerimaId') from jsonb_array_elements(public.rekap_bayar_tunai('e0000000-0000-4000-8000-000000000081')) b)
    = '["c0000000-0000-4000-8000-000000000012"]'::jsonb,
  'petugas kasir hanya melihat uang yang ia terima sendiri');

-- Pencabutan.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select public.cabut_petugas('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan_ditolak(
  $$select public.cabut_petugas('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000012')$$,
  'bukan petugas', 'petugas yang sudah dicabut tidak bisa dicabut lagi');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan_ditolak(
  $$select public.check_in_manual('e0000000-0000-4000-8000-000000000081', 'c0000000-0000-4000-8000-000000000011')$$,
  'Hanya penyelenggara, petugas', 'petugas yang dicabut tidak bisa check-in lagi');
select pg_temp.pastikan_ditolak(
  $$select public.rekap_bayar_tunai('e0000000-0000-4000-8000-000000000081')$$,
  'petugas kasir', 'petugas yang dicabut tidak bisa membuka kasir lagi');
select pg_temp.keluar();

-- ============================================================
-- 13. Sertifikat tanpa kode event dan huruf arcade (migrasi 24)
--
-- Event C milik panitia A, belum punya pengaturan sertifikat. Peserta 1
-- hadir, jadi berhak atas sertifikat.
-- ============================================================

insert into public.rsvps (event_id, user_id, user_name, status, checked_in_at) values
  ('e0000000-0000-4000-8000-00000000000c', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'checked-in', now() - interval '2 hours');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000c', '  ',
  'e0000000-0000-4000-8000-00000000000c/template-uji.pdf', 50, 45, 32, 'PressStart2P', '#FFFFFF', 'tengah', true);
select pg_temp.pastikan(
  (select kode_event is null from public.pengaturan_sertifikat where event_id = 'e0000000-0000-4000-8000-00000000000c'),
  'kode event boleh dikosongkan');
select pg_temp.pastikan(
  (select huruf from public.pengaturan_sertifikat where event_id = 'e0000000-0000-4000-8000-00000000000c') = 'PressStart2P',
  'huruf arcade bisa dipilih untuk nama');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000c', '',
      'e0000000-0000-4000-8000-00000000000c/template-uji.pdf', 50, 45, 32, 'ComicSans', '#FFFFFF', 'tengah', true)$$,
  'huruf_check', 'huruf di luar daftar tetap ditolak');
select public.sinkronkan_peserta_sertifikat('e0000000-0000-4000-8000-00000000000c');
select pg_temp.pastikan(
  (select v -> 0 ->> 'nomor' is null and jsonb_array_length(v) = 1
     from (select public.ambil_antrean_sertifikat('e0000000-0000-4000-8000-00000000000c', 10) as v) a),
  'tanpa kode event, sertifikat dibuat tanpa nomor');
select pg_temp.pastikan_ditolak(
  $$select public.simpan_pengaturan_sertifikat('e0000000-0000-4000-8000-00000000000c', 'ABC',
      'e0000000-0000-4000-8000-00000000000c/template-uji.pdf', 50, 45, 32, 'Helvetica-Bold', '#121212', 'tengah', true)$$,
  'tidak bisa diubah', 'kode event tidak bisa diisi setelah sertifikat tanpa nomor mulai dibuat');
select pg_temp.keluar();

-- ============================================================
-- 14. Check-out (migrasi 25)
--
-- Semua milik panitia A dan mewajibkan check-out, kecuali I.
--   G: selesai 10 menit lagi, jendela check-out terbuka. Peserta 1 sudah
--      check-in, peserta 2 baru terdaftar.
--   H: selesai 3 jam lagi, jendela belum terbuka.
--   I: tidak mewajibkan check-out.
--   J: selesai 2 jam lalu, pindai sudah ditutup. Peserta 1 check-in dan
--      check-out, peserta 2 hanya check-in.
-- ============================================================

insert into public.events (id, title, category, date, end_date, location, status, organizer_id, organizer_name, wajib_check_out) values
  ('e0000000-0000-4000-8000-0000000025a1', 'Uji Check-out G', 'Seminar', now() - interval '2 hours', now() + interval '10 minutes',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', true),
  ('e0000000-0000-4000-8000-0000000025a2', 'Uji Check-out H', 'Seminar', now() - interval '1 hour', now() + interval '3 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', true),
  ('e0000000-0000-4000-8000-0000000025a3', 'Uji Check-out I', 'Seminar', now() - interval '2 hours', now() + interval '10 minutes',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', false),
  ('e0000000-0000-4000-8000-0000000025a4', 'Uji Check-out J', 'Seminar', now() - interval '5 hours', now() - interval '2 hours',
   'Aula', 'approved', 'c0000000-0000-4000-8000-000000000001', 'Uji Panitia A', true);

insert into public.rsvps (event_id, user_id, user_name, status, checked_in_at, checked_out_at) values
  ('e0000000-0000-4000-8000-0000000025a1', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'checked-in', now() - interval '1 hour', null),
  ('e0000000-0000-4000-8000-0000000025a1', 'c0000000-0000-4000-8000-000000000012', 'Uji Peserta Dua', 'registered', null, null),
  ('e0000000-0000-4000-8000-0000000025a2', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'checked-in', now() - interval '1 hour', null),
  ('e0000000-0000-4000-8000-0000000025a3', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'checked-in', now() - interval '1 hour', null),
  ('e0000000-0000-4000-8000-0000000025a4', 'c0000000-0000-4000-8000-000000000011', 'Uji Peserta Satu', 'checked-in', now() - interval '4 hours', now() - interval '2 hours'),
  ('e0000000-0000-4000-8000-0000000025a4', 'c0000000-0000-4000-8000-000000000012', 'Uji Peserta Dua', 'checked-in', now() - interval '4 hours', null);

select set_config('uji.kode_g1', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-0000000025a1' and user_id = 'c0000000-0000-4000-8000-000000000011'), true);
select set_config('uji.kode_j2', (select kode_tiket from public.rsvps
  where event_id = 'e0000000-0000-4000-8000-0000000025a4' and user_id = 'c0000000-0000-4000-8000-000000000012'), true);
-- Token dua slot lalu (60 sampai 90 detik lalu): sudah basi.
select set_config('uji.token_lama',
  public.token_check_out('e0000000-0000-4000-8000-0000000025a1', public.slot_check_out_sekarang() - 2), true);

select pg_temp.pastikan(
  (select wajib_check_out from public.events_with_counts where id = 'e0000000-0000-4000-8000-0000000025a1'),
  'kolom wajib check-out ikut terbaca lewat events_with_counts');

-- Peserta tidak bisa melihat atau membuat token.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan_ditolak(
  $$select public.layar_check_out('e0000000-0000-4000-8000-0000000025a1')$$,
  'Hanya penyelenggara', 'peserta tidak bisa membuka layar check-out');
select pg_temp.pastikan_ditolak(
  $$select public.token_check_out('e0000000-0000-4000-8000-0000000025a1', 0)$$,
  'permission denied', 'pembuat token tidak bisa dipanggil langsung');
select pg_temp.pastikan_ditolak(
  $$select public.catat_check_out('e0000000-0000-4000-8000-0000000025a1', auth.uid(), 'layar')$$,
  'permission denied', 'fungsi inti check-out tidak bisa dipanggil langsung');
select pg_temp.pastikan(
  pg_temp.terlihat($$select count(*) from public.kunci_check_out$$) = 0,
  'kunci QR layar tidak terbaca pengguna');
select pg_temp.pastikan_ditolak(
  $$select public.check_out_mandiri('e0000000-0000-4000-8000-0000000025a1', 'salah')$$,
  'kedaluwarsa', 'token sembarang ditolak');
select pg_temp.pastikan_ditolak(
  format($$select public.check_out_mandiri('e0000000-0000-4000-8000-0000000025a1', %L)$$, current_setting('uji.token_lama')),
  'kedaluwarsa', 'token yang sudah berganti dua kali ditolak');

select pg_temp.masuk_tamu();
select pg_temp.pastikan_ditolak(
  $$select public.check_out_mandiri('e0000000-0000-4000-8000-0000000025a1', 'salah')$$,
  'permission denied', 'tamu tidak bisa check-out');

-- Panitia A membuka layar.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan_ditolak(
  $$select public.layar_check_out('e0000000-0000-4000-8000-0000000025a2')$$,
  'baru dibuka 2 jam', 'layar check-out belum bisa dibuka lebih dari 2 jam sebelum selesai');
select pg_temp.pastikan_ditolak(
  $$select public.layar_check_out('e0000000-0000-4000-8000-0000000025a3')$$,
  'tidak memakai check-out', 'event yang tidak mewajibkan check-out tidak punya layar');
select set_config('uji.token_g',
  public.layar_check_out('e0000000-0000-4000-8000-0000000025a1') ->> 'token', true);

-- Peserta memindai QR layar.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
do $$
declare
  v jsonb;
begin
  v := public.check_out_mandiri('e0000000-0000-4000-8000-0000000025a1', upper(current_setting('uji.token_g')));
  perform pg_temp.pastikan(v ->> 'hasil' = 'baru', 'peserta check-out sendiri lewat QR layar');
  perform pg_temp.pastikan(v -> 'peserta' ->> 'metode_check_out' = 'layar', 'cara check-out tercatat QR layar');
  perform pg_temp.pastikan(v -> 'peserta' ->> 'checked_out_at' is not null, 'jam check-out tercatat');

  v := public.check_out_mandiri('e0000000-0000-4000-8000-0000000025a1', current_setting('uji.token_g'));
  perform pg_temp.pastikan(v ->> 'hasil' = 'ulang', 'memindai lagi dikenali sebagai check-out ulang');
end $$;

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000012');
select pg_temp.pastikan_ditolak(
  format($$select public.check_out_mandiri('e0000000-0000-4000-8000-0000000025a1', %L)$$, current_setting('uji.token_g')),
  'belum check-in', 'peserta yang belum check-in tidak bisa check-out');

-- Jalur cadangan panitia.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  public.check_out_rsvp('e0000000-0000-4000-8000-0000000025a1', current_setting('uji.kode_g1')) ->> 'hasil' = 'ulang',
  'petugas memindai e-tiket peserta yang sudah check-out: dikenali sebagai ulang');
select pg_temp.pastikan_ditolak(
  $$select public.check_out_manual('e0000000-0000-4000-8000-0000000025a1', 'c0000000-0000-4000-8000-000000000012')$$,
  'belum check-in', 'check-out manual untuk yang belum check-in ditolak');
select pg_temp.pastikan_ditolak(
  format($$select public.check_out_rsvp('e0000000-0000-4000-8000-0000000025a4', %L)$$, current_setting('uji.kode_j2')),
  'sudah ditutup', 'pindai check-out lebih dari 1 jam setelah selesai ditolak');

-- Petugas check-in (panitia B dijadikan petugas di G) ikut bisa check-out.
select pg_temp.keluar();
insert into public.petugas_event (event_id, user_id, tugas_check_in, tugas_kasir) values
  ('e0000000-0000-4000-8000-0000000025a1', 'c0000000-0000-4000-8000-000000000002', true, false);
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000002');
select pg_temp.pastikan(
  public.layar_check_out('e0000000-0000-4000-8000-0000000025a1') ->> 'token' = current_setting('uji.token_g'),
  'petugas check-in bisa membuka layar check-out');
select pg_temp.pastikan(
  public.check_out_rsvp('e0000000-0000-4000-8000-0000000025a1', current_setting('uji.kode_g1')) ->> 'hasil' = 'ulang',
  'petugas check-in bisa memindai e-tiket untuk check-out');
select pg_temp.pastikan_ditolak(
  $$select public.layar_check_out('e0000000-0000-4000-8000-0000000025a4')$$,
  'Hanya penyelenggara, petugas', 'petugas tidak bisa membuka layar check-out event lain');

-- Sertifikat event J: hanya yang check-in dan check-out.
select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select public.sinkronkan_peserta_sertifikat('e0000000-0000-4000-8000-0000000025a4');
select pg_temp.keluar();
select pg_temp.pastikan(
  (select array_agg(user_id) from public.sertifikat where event_id = 'e0000000-0000-4000-8000-0000000025a4')
    = array['c0000000-0000-4000-8000-000000000011'::uuid],
  'yang check-in tanpa check-out tidak dibuatkan sertifikat');
select pg_temp.pastikan(
  (select count(*) from public.notifications
    where user_id = 'c0000000-0000-4000-8000-000000000011'
      and event_id = 'e0000000-0000-4000-8000-0000000025a1' and message like 'Check-out Anda%') = 1,
  'peserta dikabari sekali saat check-out tercatat');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  public.check_out_manual('e0000000-0000-4000-8000-0000000025a4', 'c0000000-0000-4000-8000-000000000012')
    -> 'peserta' ->> 'metode_check_out' = 'manual',
  'check-out manual tetap bisa setelah jendela ditutup');
select public.sinkronkan_peserta_sertifikat('e0000000-0000-4000-8000-0000000025a4');
select pg_temp.keluar();
select pg_temp.pastikan(
  (select count(*) from public.sertifikat where event_id = 'e0000000-0000-4000-8000-0000000025a4') = 2,
  'setelah check-out manual, sinkron ulang membuatkan sertifikatnya');

-- ============================================================
-- 15. Email peserta untuk unduhan CSV (migrasi 28)
--
-- Event D milik panitia A, dengan peserta 1 dan 2 terdaftar.
-- ============================================================

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000001');
select pg_temp.pastikan(
  (select count(*) from jsonb_array_elements(public.email_peserta_event('e0000000-0000-4000-8000-00000000000d')) e
    where e ->> 'email' in ('uji-peserta-1@contoh.invalid', 'uji-peserta-2@contoh.invalid')) = 2,
  'penyelenggara mendapat email setiap pendaftar event-nya');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000002');
select pg_temp.pastikan_ditolak(
  $$select public.email_peserta_event('e0000000-0000-4000-8000-00000000000d')$$,
  'Hanya penyelenggara', 'panitia lain tidak bisa mengambil email peserta');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000011');
select pg_temp.pastikan_ditolak(
  $$select public.email_peserta_event('e0000000-0000-4000-8000-00000000000d')$$,
  'Hanya penyelenggara', 'peserta tidak bisa mengambil email peserta lain');

select pg_temp.masuk_sebagai('c0000000-0000-4000-8000-000000000099');
select pg_temp.pastikan(
  jsonb_array_length(public.email_peserta_event('e0000000-0000-4000-8000-00000000000d')) >= 2,
  'admin bisa mengambil email peserta');

select pg_temp.masuk_tamu();
select pg_temp.pastikan_ditolak(
  $$select public.email_peserta_event('e0000000-0000-4000-8000-00000000000d')$$,
  'permission denied', 'tamu tidak bisa mengambil email peserta');
select pg_temp.keluar();

-- SQL Editor menampilkan hasil perintah terakhir. Baris ini hanya tercapai
-- kalau tidak ada satu pun uji di atas yang gagal.
select 'Semua uji lolos' as hasil;

rollback;
