/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { supabase } from '../lib/supabase';
import { OperationType, throwDbError } from '../lib/error-handler';
import { JenisPeserta, PetugasEvent, TugasPetugas } from '../types';

const TABLE = 'petugas_event';

/*
 * Petugas event (migrasi 23_petugas_event.sql). Semua lewat fungsi database:
 * browser tidak bisa menulis ke tabel petugas_event, dan kewenangan
 * penyelenggara diperiksa di sana.
 */

type Json = Record<string, unknown>;

const teks = (v: unknown): string | undefined => (typeof v === 'string' && v !== '' ? v : undefined);

export const petugasService = {
  /** Menambah petugas lewat email akunnya, atau mengubah tugas petugas yang sudah ada. */
  async simpan(
    eventId: string,
    email: string,
    tugas: { checkIn: boolean; kasir: boolean },
  ): Promise<{ userId: string; nama: string; baru: boolean }> {
    try {
      const { data, error } = await supabase.rpc('simpan_petugas', {
        p_event_id: eventId,
        p_email: email.trim(),
        p_check_in: tugas.checkIn,
        p_kasir: tugas.kasir,
      });
      if (error) throw error;
      const d = data as Json;
      return { userId: String(d.userId), nama: String(d.nama ?? ''), baru: d.baru === true };
    } catch (error) {
      throwDbError(error, OperationType.WRITE, TABLE);
    }
  },

  async cabut(eventId: string, userId: string): Promise<void> {
    try {
      const { error } = await supabase.rpc('cabut_petugas', { p_event_id: eventId, p_user_id: userId });
      if (error) throw error;
    } catch (error) {
      throwDbError(error, OperationType.DELETE, TABLE);
    }
  },

  /** Daftar petugas satu event. Hanya untuk penyelenggara dan admin. */
  async daftar(eventId: string): Promise<PetugasEvent[]> {
    try {
      const { data, error } = await supabase.rpc('daftar_petugas', { p_event_id: eventId });
      if (error) throw error;
      return ((data as Json[] | null) ?? []).map(d => ({
        userId: String(d.userId),
        nama: String(d.nama ?? ''),
        email: String(d.email ?? ''),
        jenisPeserta: teks(d.jenisPeserta) as JenisPeserta | undefined,
        tugasCheckIn: d.tugasCheckIn === true,
        tugasKasir: d.tugasKasir === true,
        ditambahkanPada: String(d.ditambahkanPada),
        jumlahCheckIn: Number(d.jumlahCheckIn ?? 0),
      }));
    } catch (error) {
      throwDbError(error, OperationType.LIST, TABLE);
    }
  },

  /** Event tempat akun yang masuk masih bertugas. */
  async tugasSaya(): Promise<TugasPetugas[]> {
    try {
      const { data, error } = await supabase.rpc('tugas_petugas_saya');
      if (error) throw error;
      return ((data as Json[] | null) ?? []).map(d => ({
        eventId: String(d.eventId),
        judul: String(d.judul ?? ''),
        mulai: String(d.mulai),
        selesai: String(d.selesai),
        lokasi: String(d.lokasi ?? ''),
        penyelenggara: String(d.penyelenggara ?? ''),
        tugasCheckIn: d.tugasCheckIn === true,
        tugasKasir: d.tugasKasir === true,
      }));
    } catch (error) {
      throwDbError(error, OperationType.LIST, TABLE);
    }
  },
};
