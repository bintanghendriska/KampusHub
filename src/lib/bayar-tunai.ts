/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { BarisRekapTunai } from '../types';

/*
 * Bayar tunai ke panitia (migrasi 22_bayar_tunai.sql). Semua aturannya
 * ditegakkan database; berkas ini hanya untuk tampilan dan pemeriksaan awal
 * di browser.
 *
 * Kode bayar memakai abjad yang sama dengan kode tiket, tetapi dicetak dengan
 * awalan TN supaya tidak tertukar dengan tiket yang berawalan KH.
 */

/** Harus sama dengan interval di pesan_bayar_tunai (migrasi 22). */
export const BATAS_BAYAR_TUNAI_JAM = 24;

const POLA_KODE = /^[2-9A-HJKMNP-Z]{8}$/;

/** "7F3K9Q2M" menjadi "TN-7F3K-9Q2M", bentuk yang ditampilkan dan diisi ke QR. */
export function formatKodeBayar(kode: string): string {
  return `TN-${kode.slice(0, 4)}-${kode.slice(4)}`;
}

/**
 * Kode dari QR atau ketikan panitia ("tn 7f3k-9q2m", "7F3K9Q2M") menjadi
 * "7F3K9Q2M", atau null kalau bukan kode bayar. Aturannya sama dengan
 * normalisasi_kode_bayar di database. Kode tiket (KH-...) sengaja ditolak.
 */
export function normalisasiKodeBayar(masukan: string): string | null {
  const v = masukan.replace(/[^A-Za-z0-9]/g, '').toUpperCase();
  if (v.length === 10 && v.startsWith('TN') && POLA_KODE.test(v.slice(2))) return v.slice(2);
  return POLA_KODE.test(v) ? v : null;
}

/** Pemeriksaan email sebelum dikirim ke database, atau null kalau boleh. */
export function galatEmailPeserta(email: string): string | null {
  const bersih = email.trim();
  if (!bersih) return 'Masukkan email akun peserta.';
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(bersih)) return 'Format email belum benar.';
  return null;
}

export interface SetoranPenerima {
  penerima: string;
  jumlahTransaksi: number;
  total: number;
}

/**
 * Total uang tunai per penerima, diurutkan dari yang terbesar. Dipakai untuk
 * mencocokkan uang yang disetor tiap panitia ke bendahara.
 */
export function setoranPerPenerima(rekap: Pick<BarisRekapTunai, 'penerima' | 'penerimaId' | 'jumlah'>[]): SetoranPenerima[] {
  const peta = new Map<string, SetoranPenerima>();
  for (const baris of rekap) {
    // Dikelompokkan per akun, bukan per nama: dua panitia bisa bernama sama.
    const kunci = baris.penerimaId ?? `nama:${baris.penerima}`;
    const ada = peta.get(kunci) ?? { penerima: baris.penerima, jumlahTransaksi: 0, total: 0 };
    ada.jumlahTransaksi += 1;
    ada.total += baris.jumlah;
    peta.set(kunci, ada);
  }
  return [...peta.values()].sort((a, b) => b.total - a.total || a.penerima.localeCompare(b.penerima, 'id'));
}

/** Waktu batas bayar tunai dalam WIB, misalnya "Sabtu, 7 Des 14.30". */
export function labelBatasTunai(iso: string): string {
  return new Date(iso).toLocaleString('id-ID', {
    weekday: 'long',
    day: 'numeric',
    month: 'short',
    hour: '2-digit',
    minute: '2-digit',
    timeZone: 'Asia/Jakarta',
  });
}
