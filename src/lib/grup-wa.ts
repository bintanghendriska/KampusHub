/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

/*
 * Tautan undangan grup WhatsApp. Pemeriksaan di sini hanya untuk memberi tahu
 * panitia lebih awal; yang benar-benar menolak tetap check constraint tabel
 * grup_event (21_grup_event.sql), dan polanya harus sama dengan yang di sana.
 *
 * Dua bentuk yang dipakai WhatsApp:
 *   https://chat.whatsapp.com/KODE
 *   https://chat.whatsapp.com/invite/KODE
 */

export const POLA_TAUTAN_GRUP = /^https:\/\/chat\.whatsapp\.com\/(invite\/)?[A-Za-z0-9_-]{8,60}$/;
export const BATAS_CATATAN_GRUP = 200;

/**
 * Merapikan tautan yang ditempel panitia: spasi dibuang, http diganti https,
 * awalan www dibuang, dan tanda tanya beserta isinya dipotong. WhatsApp sering
 * menambahkan parameter pelacak saat tautannya dibagikan dari aplikasi.
 */
export function normalisasiTautanGrup(teks: string): string {
  let hasil = teks.trim();
  if (hasil === '') return '';
  hasil = hasil.split(/[?#]/)[0];
  hasil = hasil.replace(/^http:\/\//i, 'https://');
  hasil = hasil.replace(/^(https:\/\/)www\./i, '$1');
  if (!/^https?:\/\//i.test(hasil)) hasil = `https://${hasil}`;
  return hasil.replace(/\/+$/, '');
}

/** Pesan galat untuk tautan yang bentuknya salah, atau null kalau sudah benar. */
export function galatTautanGrup(teks: string): string | null {
  const tautan = normalisasiTautanGrup(teks);
  if (tautan === '') return 'Tautan grup belum diisi.';
  if (!POLA_TAUTAN_GRUP.test(tautan)) {
    return 'Harus tautan undangan grup WhatsApp, bentuknya https://chat.whatsapp.com/... Ambil dari grup lewat Undang ke grup lalu Salin tautan.';
  }
  return null;
}

/** Pesan galat untuk catatan panitia, atau null kalau masih muat. */
export function galatCatatanGrup(catatan: string): string | null {
  const lebih = catatan.trim().length - BATAS_CATATAN_GRUP;
  if (lebih <= 0) return null;
  return `Catatan terlalu panjang: maksimal ${BATAS_CATATAN_GRUP} karakter. Kurangi ${lebih} karakter lagi.`;
}

/**
 * Potongan kode undangan untuk ditampilkan sebagai pengenal singkat, misalnya
 * saat panitia ingin memastikan tautan yang tersimpan memang yang terbaru.
 * Tautan utuhnya sengaja tidak dipakai sebagai label karena terlalu panjang.
 */
export function kodeUndangan(tautan: string): string {
  const bersih = normalisasiTautanGrup(tautan);
  // Diperiksa dulu polanya: tanpa ini, potongan terakhir URL apa pun ikut
  // terambil, misalnya "grupkampus" dari tautan Telegram.
  if (!POLA_TAUTAN_GRUP.test(bersih)) return '';
  const cocok = bersih.match(/\/([A-Za-z0-9_-]{8,60})$/);
  return cocok ? cocok[1] : '';
}
