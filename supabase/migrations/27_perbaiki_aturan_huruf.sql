-- Memastikan huruf arcade (PressStart2P) diterima pengaturan sertifikat.
--
-- Migrasi 24 mengganti aturan huruf lewat nama constraint bawaan. Jika
-- database menjalankan salinan migrasi 24 yang lebih lama, atau constraint-nya
-- bernama lain, aturan lama tetap ada dan menolak huruf arcade dengan pesan
-- "Data tidak memenuhi syarat yang ditetapkan". Di sini semua aturan yang
-- menyangkut kolom huruf dicari lalu diganti, jadi aman dijalankan berulang.
--
-- Jalankan setelah migrasi 01 sampai 26. Dulu bernama 25_perbaiki_aturan_huruf.sql
-- dan sudah dijalankan dengan nama itu; menjalankannya lagi tidak mengubah apa pun.

do $$
declare
  v_nama text;
begin
  for v_nama in
    select c.conname
      from pg_constraint c
     where c.conrelid = 'public.pengaturan_sertifikat'::regclass
       and c.contype = 'c'
       and pg_get_constraintdef(c.oid) ilike '%huruf%'
  loop
    execute format('alter table public.pengaturan_sertifikat drop constraint %I', v_nama);
  end loop;
end $$;

alter table public.pengaturan_sertifikat add constraint pengaturan_sertifikat_huruf_check
  check (huruf in ('Helvetica', 'Helvetica-Bold', 'Times-Roman', 'Times-Bold', 'Courier', 'Courier-Bold', 'PressStart2P'));

-- Kolom kode event juga dipastikan boleh kosong (migrasi 24).
alter table public.pengaturan_sertifikat alter column kode_event drop not null;

-- Hasil: aturan yang sekarang berlaku. Harus ada PressStart2P di dalamnya.
select c.conname as aturan, pg_get_constraintdef(c.oid) as isi
  from pg_constraint c
 where c.conrelid = 'public.pengaturan_sertifikat'::regclass
   and c.contype = 'c';
