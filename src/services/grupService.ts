/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { supabase } from '../lib/supabase';
import { logDbError, throwDbError, OperationType } from '../lib/error-handler';
import { GrupEventRow, rowToGrupEvent } from '../lib/mappers';
import { GrupEvent } from '../types';
import { normalisasiTautanGrup } from '../lib/grup-wa';

const TABLE = 'grup_event';

/*
 * Tautan grup WhatsApp per event. Policy "baca grup bagi pemegang kursi"
 * (21_grup_event.sql) yang menentukan siapa boleh membacanya: peserta yang
 * sudah punya kursi, penyelenggara, dan admin. Peserta daftar tunggu dan orang
 * yang belum membayar tidak termasuk, jadi tampilan tidak perlu menjaganya
 * sendiri; yang tidak berhak menerima null.
 *
 * Disimpan terpisah dari tabel events dengan sengaja: kolom di events terbaca
 * semua pengguna terdaftar lewat API, walaupun tombolnya disembunyikan.
 */
export const grupService = {
  /** Tautan grup sebuah event, atau null kalau belum ada atau tidak berhak. */
  async untukEvent(eventId: string): Promise<GrupEvent | null> {
    try {
      const { data, error } = await supabase
        .from(TABLE)
        .select('*')
        .eq('event_id', eventId)
        .maybeSingle();
      if (error) throw error;
      return data ? rowToGrupEvent(data as GrupEventRow) : null;
    } catch (error) {
      logDbError(error, OperationType.GET, TABLE);
      return null;
    }
  },

  /**
   * Menyimpan atau mengganti tautan grup. Dipakai juga untuk event yang sudah
   * tayang: karena tabelnya terpisah, menambahkan tautan tidak menyentuh baris
   * event sama sekali, jadi tidak memicu trigger perubahan event maupun
   * notifikasi "event berubah" kepada peserta.
   */
  async simpan(eventId: string, tautan: string, catatan?: string): Promise<GrupEvent> {
    try {
      const { data, error } = await supabase
        .from(TABLE)
        .upsert(
          {
            event_id: eventId,
            tautan: normalisasiTautanGrup(tautan),
            catatan: catatan?.trim() ? catatan.trim() : null,
          },
          { onConflict: 'event_id' },
        )
        .select()
        .single();
      if (error) throw error;
      return rowToGrupEvent(data as GrupEventRow);
    } catch (error) {
      throwDbError(error, OperationType.WRITE, TABLE);
    }
  },

  /** Menghapus tautan grup, misalnya saat grupnya dibubarkan. */
  async hapus(eventId: string): Promise<void> {
    try {
      const { error } = await supabase.from(TABLE).delete().eq('event_id', eventId);
      if (error) throw error;
    } catch (error) {
      throwDbError(error, OperationType.DELETE, TABLE);
    }
  },
};
