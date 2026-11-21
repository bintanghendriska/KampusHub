/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { Voucher } from '../types';
import { HARGA_MINIMAL } from './pembayaran';

/*
 * Aturan voucher di sisi klien. Semuanya hanya untuk memberi tahu pengguna
 * lebih awal; yang benar-benar menolak tetap basis data (19_voucher.sql),
 * karena potongan dihitung di sana dan tidak pernah dikirim dari browser.
 *
 * Angka-angka di sini harus sama dengan migrasi 19: panjang kode 4 sampai 20,
 * potongan minimal Rp 1.000, dan sisa bayar minimal Rp 1.000.
 */

export const PANJANG_KODE_MIN = 4;
export const PANJANG_KODE_MAKS = 20;
export const POTONGAN_MINIMAL = 1000;
/** Tagihan tidak boleh nol: Midtrans menolaknya, dan jalur gratis punya fungsinya sendiri. */
export const SISA_BAYAR_MINIMAL = HARGA_MINIMAL;

/**
 * Merapikan kode yang diketik peserta menjadi bentuk yang disimpan database.
 * Spasi dan tanda hubung dibuang, karena orang sering menyalin kode dari
 * poster dengan pemisah, misalnya "milad-10" atau "MILAD 10".
 */
export function normalisasiKode(teks: string): string {
  return teks.toUpperCase().replace(/[^A-Z0-9]/g, '');
}

/** Pesan galat untuk kode yang bentuknya salah, atau null kalau sudah benar. */
export function galatKode(teks: string): string | null {
  const kode = normalisasiKode(teks);
  if (kode === '') return 'Kode voucher belum diisi.';
  if (kode.length < PANJANG_KODE_MIN) return `Kode voucher minimal ${PANJANG_KODE_MIN} karakter.`;
  if (kode.length > PANJANG_KODE_MAKS) return `Kode voucher maksimal ${PANJANG_KODE_MAKS} karakter.`;
  return null;
}

/** Potongan terbesar yang masih menyisakan tagihan yang sah. */
export function potonganMaksimal(harga: number): number {
  return harga - SISA_BAYAR_MINIMAL;
}

/**
 * Potongan yang benar-benar dipakai. Sama dengan `least()` di migrasi 19:
 * voucher yang dibuat sebelum harga event diturunkan tetap tidak boleh
 * membuat tagihan jatuh di bawah batas minimal.
 */
export function potonganEfektif(potongan: number, harga: number): number {
  return Math.max(0, Math.min(potongan, potonganMaksimal(harga)));
}

/** Nominal yang harus dibayar setelah potongan. */
export function totalSetelahPotongan(harga: number, potongan: number): number {
  return harga - potonganEfektif(potongan, harga);
}

/** Pesan galat untuk form panitia, atau null kalau nilainya sah. */
export function galatPotongan(potongan: number, harga: number): string | null {
  if (!Number.isFinite(potongan) || potongan < POTONGAN_MINIMAL) {
    return `Potongan minimal Rp ${POTONGAN_MINIMAL.toLocaleString('id-ID')}.`;
  }
  if (harga <= 0) return 'Event ini gratis, jadi tidak memerlukan voucher.';
  const maksimal = potonganMaksimal(harga);
  if (maksimal < POTONGAN_MINIMAL) {
    return `Harga tiket Rp ${harga.toLocaleString('id-ID')} terlalu kecil untuk diberi voucher.`;
  }
  if (potongan > maksimal) {
    return `Potongan paling banyak Rp ${maksimal.toLocaleString('id-ID')}, supaya sisa bayarnya minimal Rp ${SISA_BAYAR_MINIMAL.toLocaleString('id-ID')}.`;
  }
  return null;
}

/** Sisa kuota voucher, atau null kalau tanpa batas. */
export function sisaKuota(voucher: Pick<Voucher, 'kuota' | 'terpakai'>): number | null {
  if (voucher.kuota == null) return null;
  return Math.max(0, voucher.kuota - voucher.terpakai);
}

export type StatusVoucher = 'berlaku' | 'nonaktif' | 'kedaluwarsa' | 'habis';

/**
 * Keadaan voucher untuk ditampilkan di daftar panitia. Urutan pemeriksaannya
 * sama dengan periksa_voucher di database, supaya keterangan di layar tidak
 * berbeda dengan alasan penolakan yang diterima peserta.
 */
export function statusVoucher(voucher: Voucher, now: number = Date.now()): StatusVoucher {
  if (!voucher.aktif) return 'nonaktif';
  if (voucher.berlakuSampai && now > new Date(voucher.berlakuSampai).getTime()) return 'kedaluwarsa';
  const sisa = sisaKuota(voucher);
  if (sisa !== null && sisa <= 0) return 'habis';
  return 'berlaku';
}

export function labelStatusVoucher(status: StatusVoucher): string {
  switch (status) {
    case 'nonaktif': return 'Dimatikan';
    case 'kedaluwarsa': return 'Kedaluwarsa';
    case 'habis': return 'Kuota habis';
    default: return 'Berlaku';
  }
}
