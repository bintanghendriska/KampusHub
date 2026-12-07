/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { supabase } from '../lib/supabase';
import { OperationType, throwDbError } from '../lib/error-handler';
import {
  AkunPesertaTunai,
  BarisRekapTunai,
  HasilBayarTunai,
  JenisPeserta,
  PesertaTunai,
  PratinjauKodeBayar,
  StatusPembayaran,
} from '../types';

const TABLE = 'pembayaran';

/*
 * Bayar tunai ke panitia (migrasi 22_bayar_tunai.sql). Semua jalurnya lewat
 * fungsi database: browser tidak pernah menulis ke tabel pembayaran, dan
 * nominalnya selalu diambil dari harga event.
 *
 * Jalur A: peserta memesan kode bayar, panitia menerima kode itu.
 * Jalur B: panitia mencari akun peserta dari email, lalu mendaftarkannya.
 */

type Json = Record<string, unknown>;

const teks = (v: unknown): string | undefined => (typeof v === 'string' && v !== '' ? v : undefined);

function bacaPeserta(d: Json): PesertaTunai {
  return {
    nama: String(d.nama ?? ''),
    jenisPeserta: teks(d.jenisPeserta) as JenisPeserta | undefined,
    fakultas: teks(d.fakultas),
    jurusan: teks(d.jurusan),
    angkatan: teks(d.angkatan),
    asalInstansi: teks(d.asalInstansi),
  };
}

function bacaHasil(d: Json): HasilBayarTunai {
  return {
    ...bacaPeserta(d),
    orderId: String(d.orderId),
    jumlah: Number(d.jumlah),
    kodeTiket: String(d.kodeTiket ?? ''),
  };
}

export interface KodeBayarSaya {
  orderId: string;
  kodeBayar: string;
  jumlah: number;
  batasBayar: string;
}

export const bayarTunaiService = {
  /** Peserta memesan kode bayar tunai. Kode yang masih berlaku dikembalikan lagi, bukan dibuat baru. */
  async pesan(eventId: string): Promise<KodeBayarSaya> {
    try {
      const { data, error } = await supabase.rpc('pesan_bayar_tunai', { p_event_id: eventId });
      if (error) throw error;
      const d = data as Json;
      return {
        orderId: String(d.orderId),
        kodeBayar: String(d.kodeBayar),
        jumlah: Number(d.jumlah),
        batasBayar: String(d.batasBayar),
      };
    } catch (error) {
      throwDbError(error, OperationType.CREATE, TABLE);
    }
  },

  /** Peserta membatalkan kode bayarnya, misalnya untuk membayar dengan QRIS. Kursinya dilepas. */
  async batalkan(eventId: string): Promise<void> {
    try {
      const { error } = await supabase.rpc('batalkan_bayar_tunai', { p_event_id: eventId });
      if (error) throw error;
    } catch (error) {
      throwDbError(error, OperationType.UPDATE, TABLE);
    }
  },

  /** Panitia melihat pemilik dan nominal sebuah kode sebelum menerima uang. */
  async cekKode(eventId: string, kode: string): Promise<PratinjauKodeBayar> {
    try {
      const { data, error } = await supabase.rpc('cek_kode_bayar', { p_event_id: eventId, p_kode: kode });
      if (error) throw error;
      const d = data as Json;
      return {
        ...bacaPeserta(d),
        kodeBayar: String(d.kodeBayar),
        status: d.status as StatusPembayaran,
        jumlah: Number(d.jumlah),
        batasBayar: String(d.batasBayar),
        dibayarPada: teks(d.dibayarPada),
      };
    } catch (error) {
      throwDbError(error, OperationType.GET, TABLE);
    }
  },

  /** Panitia menerima uang untuk sebuah kode bayar; tiket peserta langsung terbit. */
  async terimaKode(eventId: string, kode: string): Promise<HasilBayarTunai> {
    try {
      const { data, error } = await supabase.rpc('terima_bayar_tunai', { p_event_id: eventId, p_kode: kode });
      if (error) throw error;
      return bacaHasil(data as Json);
    } catch (error) {
      throwDbError(error, OperationType.UPDATE, TABLE);
    }
  },

  /** Panitia mencari akun peserta yang datang langsung, dari emailnya. */
  async cariAkun(eventId: string, email: string): Promise<AkunPesertaTunai> {
    try {
      const { data, error } = await supabase.rpc('cari_peserta_tunai', { p_event_id: eventId, p_email: email });
      if (error) throw error;
      const d = data as Json;
      return { ...bacaPeserta(d), userId: String(d.userId), sudahTerdaftar: d.sudahTerdaftar === true };
    } catch (error) {
      throwDbError(error, OperationType.GET, TABLE);
    }
  },

  /** Panitia menerima uang dari peserta yang datang langsung dan mendaftarkannya. */
  async daftarkan(eventId: string, userId: string): Promise<HasilBayarTunai> {
    try {
      const { data, error } = await supabase.rpc('daftarkan_bayar_tunai', { p_event_id: eventId, p_user_id: userId });
      if (error) throw error;
      return bacaHasil(data as Json);
    } catch (error) {
      throwDbError(error, OperationType.CREATE, TABLE);
    }
  },

  /**
   * Khusus admin: membatalkan pembayaran tunai yang keliru diterima. Tiket
   * peserta dicabut, dan alasannya tercatat serta dikirim ke peserta.
   */
  async batalkanTerima(orderId: string, alasan: string): Promise<void> {
    try {
      const { error } = await supabase.rpc('batalkan_terima_tunai', { p_order_id: orderId, p_alasan: alasan });
      if (error) throw error;
    } catch (error) {
      throwDbError(error, OperationType.UPDATE, TABLE);
    }
  },

  /** Semua pembayaran tunai yang sudah diterima di event ini, beserta penerimanya. */
  async rekap(eventId: string): Promise<BarisRekapTunai[]> {
    try {
      const { data, error } = await supabase.rpc('rekap_bayar_tunai', { p_event_id: eventId });
      if (error) throw error;
      return ((data as Json[] | null) ?? []).map(d => ({
        orderId: String(d.orderId),
        nama: String(d.nama ?? ''),
        jumlah: Number(d.jumlah),
        dibayarPada: String(d.dibayarPada),
        penerimaId: teks(d.penerimaId),
        penerima: String(d.penerima ?? ''),
        jalur: d.jalur === 'langsung' ? 'langsung' : 'kode',
      }));
    } catch (error) {
      throwDbError(error, OperationType.LIST, TABLE);
    }
  },
};
