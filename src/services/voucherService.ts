/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { supabase } from '../lib/supabase';
import { logDbError, throwDbError, OperationType } from '../lib/error-handler';
import { VoucherRow, rowToVoucher } from '../lib/mappers';
import { HasilVoucher, Voucher } from '../types';
import { normalisasiKode } from '../lib/voucher';

const TABLE = 'voucher';

/*
 * Voucher potongan harga. Policy "kelola voucher event sendiri" membatasi
 * seluruh tabel ini ke penyelenggara event yang bersangkutan dan admin, jadi
 * peserta tidak punya jalan membaca daftar kodenya. Peserta hanya bisa
 * menguji satu kode lewat fungsi periksa_voucher, yang dibatasi 10 percobaan
 * per menit supaya kode tidak bisa ditebak paksa.
 */
export const voucherService = {
  /**
   * Daftar voucher sebuah event beserta jumlah pemakaiannya.
   *
   * Pemakaian dihitung dari tabel pembayaran, bukan dari kolom penghitung,
   * supaya angkanya tidak bisa meleset. Diambil sekali untuk seluruh event
   * lalu dihitung di sini, bukan sekali per voucher.
   */
  async untukEvent(eventId: string): Promise<Voucher[]> {
    try {
      const [daftar, pemakaian] = await Promise.all([
        supabase.from(TABLE).select('*').eq('event_id', eventId).order('created_at', { ascending: false }),
        supabase
          .from('pembayaran')
          .select('kode_voucher')
          .eq('event_id', eventId)
          .not('kode_voucher', 'is', null)
          .in('status', ['menunggu', 'lunas']),
      ]);
      if (daftar.error) throw daftar.error;
      if (pemakaian.error) throw pemakaian.error;

      const hitung = new Map<string, number>();
      for (const baris of (pemakaian.data as { kode_voucher: string }[])) {
        hitung.set(baris.kode_voucher, (hitung.get(baris.kode_voucher) ?? 0) + 1);
      }
      return (daftar.data as VoucherRow[]).map(row => rowToVoucher(row, hitung.get(row.kode) ?? 0));
    } catch (error) {
      logDbError(error, OperationType.LIST, TABLE);
      return [];
    }
  },

  /** Membuat voucher baru. Kode dirapikan dulu supaya seragam dengan database. */
  async buat(input: {
    kode: string;
    eventId: string;
    potongan: number;
    kuota?: number;
    berlakuSampai?: string;
    dibuatOleh: string;
  }): Promise<Voucher> {
    try {
      const { data, error } = await supabase
        .from(TABLE)
        .insert({
          kode: normalisasiKode(input.kode),
          event_id: input.eventId,
          potongan: input.potongan,
          kuota: input.kuota ?? null,
          berlaku_sampai: input.berlakuSampai ?? null,
          dibuat_oleh: input.dibuatOleh,
        })
        .select()
        .single();
      if (error) throw error;
      return rowToVoucher(data as VoucherRow);
    } catch (error) {
      throwDbError(error, OperationType.CREATE, TABLE);
    }
  },

  /** Menyalakan atau mematikan voucher tanpa menghapusnya, supaya jejaknya tetap ada. */
  async setAktif(kode: string, aktif: boolean): Promise<void> {
    try {
      const { error } = await supabase.from(TABLE).update({ aktif }).eq('kode', kode);
      if (error) throw error;
    } catch (error) {
      throwDbError(error, OperationType.UPDATE, TABLE);
    }
  },

  /**
   * Menghapus voucher. Kode yang terlanjur dipakai tetap tercatat di baris
   * pembayaran, karena kolom itu sengaja tidak memakai foreign key.
   */
  async hapus(kode: string): Promise<void> {
    try {
      const { error } = await supabase.from(TABLE).delete().eq('kode', kode);
      if (error) throw error;
    } catch (error) {
      throwDbError(error, OperationType.DELETE, TABLE);
    }
  },

  /**
   * Memeriksa kode milik peserta sebelum tagihan dibuat. Tidak menahan kursi
   * dan tidak membuat transaksi, jadi aman dipanggil berulang. Kode yang
   * salah bukan galat, melainkan jawaban `sah: false` beserta alasannya.
   */
  async periksa(eventId: string, kode: string): Promise<HasilVoucher> {
    const { data, error } = await supabase.rpc('periksa_voucher', {
      p_event_id: eventId,
      p_kode: normalisasiKode(kode),
    });
    if (error) {
      // Pembatas permintaan dan sesi yang putus memang pantas dilaporkan.
      throwDbError(error, OperationType.GET, 'periksa_voucher');
    }
    return data as HasilVoucher;
  },
};
