-- 21_grup_event.sql
--
-- Tautan grup WhatsApp per event, untuk kabar susulan dari panitia.
--
-- Mengapa tabel sendiri, bukan kolom di events:
--
--   Policy "baca event disetujui" mengizinkan semua pengguna terdaftar membaca
--   baris event. Kalau tautannya jadi kolom di sana, setiap orang yang sudah
--   masuk bisa membacanya lewat API walaupun tombolnya disembunyikan di
--   tampilan, termasuk orang yang belum membayar. Deskripsi event lebih parah
--   lagi, karena ikut tampil di halaman publik tanpa login.
--
--   Dengan tabel terpisah, tautannya punya aturan bacanya sendiri: hanya
--   pemegang kursi, penyelenggara, dan admin.
--
-- Satu aturan itu sekaligus menjawab syarat "sudah bayar". Untuk event
-- berbayar, baris rsvps baru terbit setelah konfirmasi_pembayaran menandai
-- transaksinya lunas, jadi yang belum membayar memang belum punya kursi.
-- Untuk event gratis berlaku sejak mendaftar. Peserta daftar tunggu tidak
-- termasuk, karena kursinya belum ada.
--
-- Batasan yang tidak bisa diselesaikan sistem: tautan undangan WhatsApp bisa
-- diteruskan ke siapa pun begitu satu peserta menerimanya, dan peserta yang
-- membatalkan pendaftaran tidak otomatis keluar dari grup. Keduanya urusan
-- panitia di WhatsApp, bukan di sini.

-- ============================================================
-- 1. Tabel
-- ============================================================

create table if not exists public.grup_event (
  event_id        uuid primary key references public.events (id) on delete cascade,
  -- Hanya tautan undangan WhatsApp. Tanpa pembatasan ini, kolomnya bisa
  -- dipakai menaruh tautan apa saja, dan aplikasi menjadi perantara tautan
  -- sembarangan kepada peserta yang sudah membayar.
  tautan          text not null
                  check (tautan ~ '^https://chat\.whatsapp\.com/(invite/)?[A-Za-z0-9_-]{8,60}$'),
  -- Keterangan singkat dari panitia, misalnya "Grup peserta seminar, bukan panitia".
  catatan         text check (catatan is null or char_length(catatan) <= 200),
  diperbarui_pada timestamptz not null default now()
);

alter table public.grup_event enable row level security;

-- ============================================================
-- 2. Aturan akses
-- ============================================================

drop policy if exists "baca grup bagi pemegang kursi" on public.grup_event;
create policy "baca grup bagi pemegang kursi" on public.grup_event
  for select to authenticated
  using (
    public.is_admin()
    or public.is_organizer_of(event_id)
    or exists (
      select 1 from public.rsvps r
       where r.event_id = grup_event.event_id
         and r.user_id = auth.uid()
         and r.status in ('registered', 'checked-in')
    )
  );

drop policy if exists "penyelenggara atau admin mengelola grup" on public.grup_event;
create policy "penyelenggara atau admin mengelola grup" on public.grup_event
  for all to authenticated
  using (public.is_admin() or public.is_organizer_of(event_id))
  with check (public.is_admin() or public.is_organizer_of(event_id));

-- ============================================================
-- 3. Penanda waktu perubahan
--
-- Grup sering dibuat ulang panitia, jadi kapan tautannya terakhir diganti
-- berguna saat ada peserta yang mengaku tautannya tidak berlaku.
-- ============================================================

create or replace function public.sentuh_grup_event()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.diperbarui_pada := now();
  return new;
end;
$$;

revoke all on function public.sentuh_grup_event() from public, anon, authenticated;

drop trigger if exists sentuh_grup_event on public.grup_event;
create trigger sentuh_grup_event
  before update on public.grup_event
  for each row execute function public.sentuh_grup_event();
