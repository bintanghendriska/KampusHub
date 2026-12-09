/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import type { TugasPetugas, UserRole } from '../types';

/*
 * Aturan petugas event (migrasi 23_petugas_event.sql) yang ikut dipakai
 * tampilan. Yang benar-benar menolak tetap fungsi database; di sini hanya
 * untuk menentukan tombol dan halaman mana yang ditampilkan.
 */

/** Batas petugas per event. Sama dengan simpan_petugas di database. */
export const MAKS_PETUGAS = 20;

/** Hak petugas berakhir 1 jam setelah acara selesai, sama dengan tutupnya pindai tiket. */
export const MASA_TUGAS_SETELAH_SELESAI_MS = 60 * 60 * 1000;

export function masihBertugas(selesai: string | Date, sekarang: number = Date.now()): boolean {
  return sekarang <= new Date(selesai).getTime() + MASA_TUGAS_SETELAH_SELESAI_MS;
}

/** "Check-in", "Kasir tunai", atau "Check-in dan kasir tunai". */
export function labelTugas(checkIn: boolean, kasir: boolean): string {
  if (checkIn && kasir) return 'Check-in dan kasir tunai';
  if (kasir) return 'Kasir tunai';
  return 'Check-in';
}

export interface AksesEvent {
  checkIn: boolean;
  kasir: boolean;
  /** Benar jika aksesnya datang dari tugas petugas, bukan dari penyelenggara atau admin. */
  sebagaiPetugas: boolean;
}

/**
 * Hak akun di halaman Scanner Tiket dan Kasir Tunai untuk satu event.
 * Penyelenggara dan admin selalu boleh keduanya. Akun lain hanya lewat tugas
 * petugas yang masih berlaku.
 */
export function aksesEvent(
  akun: { uid: string; role: UserRole } | null | undefined,
  event: { id: string; organizerId: string },
  tugas: TugasPetugas[],
  sekarang: number = Date.now(),
): AksesEvent {
  if (!akun) return { checkIn: false, kasir: false, sebagaiPetugas: false };
  if (akun.role === 'admin' || akun.uid === event.organizerId) {
    return { checkIn: true, kasir: true, sebagaiPetugas: false };
  }
  const t = tugas.find(x => x.eventId === event.id && masihBertugas(x.selesai, sekarang));
  if (!t) return { checkIn: false, kasir: false, sebagaiPetugas: false };
  return { checkIn: t.tugasCheckIn, kasir: t.tugasKasir, sebagaiPetugas: true };
}

/** Pesan untuk isian email petugas, atau null jika bentuknya wajar. */
export function galatEmailPetugas(email: string): string | null {
  const e = email.trim();
  if (!e) return 'Masukkan email akun petugas.';
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)) return 'Format email belum benar.';
  return null;
}
