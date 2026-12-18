/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { MetodeCheckIn, MetodeCheckOut } from '../types';
import { JadwalEvent, rentangEvent } from './event-phase';

/*
 * Jendela check-in, sama dengan aturan di fungsi check_in_rsvp dan
 * check_in_manual (14_tiket_dan_check_in.sql). Kalau angkanya diubah, ubah
 * juga di sana. Database yang menolak; di sini hanya untuk tampilan.
 */

/** Check-in dibuka sekian lama sebelum acara dimulai. */
export const BUKA_SEBELUM_MULAI_MS = 2 * 60 * 60 * 1000;

/** Pindai dan ketik kode ditutup sekian lama setelah acara selesai. */
export const TUTUP_SETELAH_SELESAI_MS = 60 * 60 * 1000;

export type StatusJendelaCheckIn = 'belum-buka' | 'buka' | 'pindai-ditutup';

export function jendelaCheckIn(jadwal: JadwalEvent): { buka: Date; tutupPindai: Date } {
  const { start, end } = rentangEvent(jadwal);
  return {
    buka: new Date(start - BUKA_SEBELUM_MULAI_MS),
    tutupPindai: new Date(end + TUTUP_SETELAH_SELESAI_MS),
  };
}

/**
 * belum-buka: belum bisa check-in sama sekali.
 * buka: pindai QR, ketik kode, dan check-in manual bisa dipakai.
 * pindai-ditutup: tinggal check-in manual dari daftar peserta.
 */
export function statusJendelaCheckIn(jadwal: JadwalEvent, sekarang: number = Date.now()): StatusJendelaCheckIn {
  const { buka, tutupPindai } = jendelaCheckIn(jadwal);
  if (sekarang < buka.getTime()) return 'belum-buka';
  if (sekarang > tutupPindai.getTime()) return 'pindai-ditutup';
  return 'buka';
}

/*
 * Jendela check-out, sama dengan pastikan_jendela_check_out di
 * 26_check_out_2_jam.sql: dibuka 2 jam sebelum acara selesai, tapi tidak
 * sebelum acara mulai, dan ditutup pada batas yang sama dengan pindai check-in.
 */

/** Check-out dibuka sekian lama sebelum acara selesai. */
export const CHECK_OUT_SEBELUM_SELESAI_MS = 2 * 60 * 60 * 1000;

export function jendelaCheckOut(jadwal: JadwalEvent): { buka: Date; tutup: Date } {
  const { start, end } = rentangEvent(jadwal);
  return {
    buka: new Date(Math.max(start, end - CHECK_OUT_SEBELUM_SELESAI_MS)),
    tutup: new Date(end + TUTUP_SETELAH_SELESAI_MS),
  };
}

/** Sama artinya dengan statusJendelaCheckIn, untuk check-out. */
export function statusJendelaCheckOut(jadwal: JadwalEvent, sekarang: number = Date.now()): StatusJendelaCheckIn {
  const { buka, tutup } = jendelaCheckOut(jadwal);
  if (sekarang < buka.getTime()) return 'belum-buka';
  if (sekarang > tutup.getTime()) return 'pindai-ditutup';
  return 'buka';
}

export function labelMetodeCheckIn(metode?: MetodeCheckIn | MetodeCheckOut): string {
  switch (metode) {
    case 'layar': return 'QR layar';
    case 'qr': return 'Pindai QR';
    case 'kode': return 'Ketik kode';
    case 'manual': return 'Manual';
    default: return 'Check-in';
  }
}

/** Jam dalam WIB, misalnya "08.15". */
export function jamWib(waktu: string | Date): string {
  return new Date(waktu).toLocaleTimeString('id-ID', {
    hour: '2-digit',
    minute: '2-digit',
    timeZone: 'Asia/Jakarta',
  });
}

/** Tiket yang sama dalam rentang ini dianggap masih tiket yang tadi, bukan pindai ulang. */
export const JEDA_TIKET_SAMA_MS = 10_000;

/**
 * Kamera membaca QR berkali-kali per detik, dan peserta sering masih
 * mengarahkan ponselnya ke kamera setelah tercatat. Bacaan seperti itu bukan
 * pindai ulang, jadi tidak dikirim lagi ke database. Jika dikirim, petugas
 * melihat "sudah check-in sebelumnya" untuk orang yang barusan berhasil.
 *
 * Pindai ulang sungguhan, misalnya tangkapan layar tiket yang dipakai orang
 * lain, tetap terdeteksi karena datang setelah jeda ini lewat.
 */
export function abaikanPindaiBeruntun(
  terakhir: { kunci: string; waktu: number } | null,
  kunci: string,
  sekarang: number = Date.now(),
): boolean {
  return !!terakhir && terakhir.kunci === kunci && sekarang - terakhir.waktu < JEDA_TIKET_SAMA_MS;
}
