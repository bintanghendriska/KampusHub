/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import { Suspense, lazy } from 'react';
import { BrowserRouter as Router, Routes, Route, Navigate } from 'react-router-dom';
import { AuthProvider } from './contexts/AuthContext';
import { ToastProvider } from './contexts/ToastContext';
import { Layout } from './components/Layout';
import { Guard } from './components/Guard';
import { PageLoader } from './components/PageLoader';
import { BatasGalat } from './components/BatasGalat';
import { GerbangPublik } from './components/GerbangPublik';
import { SetupNotice } from './components/SetupNotice';
import { konfigurasiSupabaseAda } from './lib/supabase';

/*
 * Tiap halaman dimuat terpisah (code splitting). Halaman berat seperti scanner
 * (html5-qrcode), form event (AI), dan sertifikat (jsPDF) baru diunduh saat
 * dibuka, sehingga kunjungan pertama jauh lebih ringan.
 */
const Home = lazy(() => import('./pages/Home').then(m => ({ default: m.Home })));
const ExploreEvents = lazy(() => import('./pages/ExploreEvents').then(m => ({ default: m.ExploreEvents })));
const Login = lazy(() => import('./pages/Login').then(m => ({ default: m.Login })));
const Register = lazy(() => import('./pages/Register').then(m => ({ default: m.Register })));
const CompleteProfile = lazy(() => import('./pages/CompleteProfile').then(m => ({ default: m.CompleteProfile })));
const EventDetail = lazy(() => import('./pages/EventDetail').then(m => ({ default: m.EventDetail })));
const CreateEvent = lazy(() => import('./pages/CreateEvent').then(m => ({ default: m.CreateEvent })));
const Profile = lazy(() => import('./pages/Profile').then(m => ({ default: m.Profile })));
const Notifications = lazy(() => import('./pages/Notifications').then(m => ({ default: m.Notifications })));
const Dashboard = lazy(() => import('./pages/Dashboard').then(m => ({ default: m.Dashboard })));
const MyRSVPs = lazy(() => import('./pages/MyRSVPs').then(m => ({ default: m.MyRSVPs })));
const SavedEvents = lazy(() => import('./pages/SavedEvents').then(m => ({ default: m.SavedEvents })));
const TicketScanner = lazy(() => import('./pages/TicketScanner').then(m => ({ default: m.TicketScanner })));
const EventAnalytics = lazy(() => import('./pages/EventAnalytics').then(m => ({ default: m.EventAnalytics })));
const SertifikatEvent = lazy(() => import('./pages/SertifikatEvent').then(m => ({ default: m.SertifikatEvent })));
const SertifikatSaya = lazy(() => import('./pages/SertifikatSaya').then(m => ({ default: m.SertifikatSaya })));
const VerifyCertificate = lazy(() => import('./pages/VerifyCertificate').then(m => ({ default: m.VerifyCertificate })));
const LupaSandi = lazy(() => import('./pages/LupaSandi').then(m => ({ default: m.LupaSandi })));
const AturSandi = lazy(() => import('./pages/AturSandi').then(m => ({ default: m.AturSandi })));
const VoucherEvent = lazy(() => import('./pages/VoucherEvent').then(m => ({ default: m.VoucherEvent })));
const TimPetugas = lazy(() => import('./pages/TimPetugas').then(m => ({ default: m.TimPetugas })));
const LayarCheckOut = lazy(() => import('./pages/LayarCheckOut').then(m => ({ default: m.LayarCheckOut })));
const CheckOutMandiri = lazy(() => import('./pages/CheckOutMandiri').then(m => ({ default: m.CheckOutMandiri })));
const KasirTunai = lazy(() => import('./pages/KasirTunai').then(m => ({ default: m.KasirTunai })));
const SyaratKetentuan = lazy(() => import('./pages/Informasi').then(m => ({ default: m.SyaratKetentuan })));
const KebijakanRefund = lazy(() => import('./pages/Informasi').then(m => ({ default: m.KebijakanRefund })));
const KebijakanPrivasi = lazy(() => import('./pages/Informasi').then(m => ({ default: m.KebijakanPrivasi })));
const Kontak = lazy(() => import('./pages/Informasi').then(m => ({ default: m.Kontak })));

export default function App() {
  // Tanpa kunci Supabase, setiap halaman hanya akan gagal memuat data. Lebih
  // berguna menjelaskan apa yang kurang daripada menampilkan galat jaringan.
  if (!konfigurasiSupabaseAda) return <SetupNotice />;

  return (
    <Router>
      <AuthProvider>
        <ToastProvider>
        <Suspense fallback={<PageLoader />}>
        {/* Jaring terakhir untuk halaman di luar Layout, seperti Daftar dan Verifikasi. */}
        <BatasGalat>
        <Routes>
          {/* Public Routes */}
          <Route path="/login" element={<Login />} />
          <Route path="/register" element={<Register />} />
          <Route path="/lupa-sandi" element={<LupaSandi />} />
          {/* Tidak dibungkus Guard: sesinya baru terpasang dari token di URL. */}
          <Route path="/atur-sandi" element={<AturSandi />} />
          {/* Tidak dibungkus Guard: tautannya tercetak di sertifikat dan dibuka pihak luar tanpa akun. */}
          <Route path="/verify/:code" element={<VerifyCertificate />} />
          {/* Halaman kebijakan: dibuka tanpa login, termasuk oleh peninjau Midtrans. */}
          <Route path="/syarat-ketentuan" element={<SyaratKetentuan />} />
          <Route path="/kebijakan-refund" element={<KebijakanRefund />} />
          <Route path="/kebijakan-privasi" element={<KebijakanPrivasi />} />
          <Route path="/kontak" element={<Kontak />} />
          <Route path="/complete-profile" element={<Guard><CompleteProfile /></Guard>} />
          {/* Tanpa Layout: ditampilkan layar penuh di TV atau proyektor. */}
          <Route path="/event/:id/layar-check-out" element={<Guard><LayarCheckOut /></Guard>} />

          {/* Protected Routes. Di "/", pengunjung yang belum masuk melihat halaman depan publik. */}
          <Route element={<GerbangPublik />}>
          <Route element={<Layout />}>
            <Route path="/" element={<Guard><Home /></Guard>} />
            <Route path="/explore" element={<Guard><ExploreEvents /></Guard>} />
            <Route path="/event/:id" element={<Guard><EventDetail /></Guard>} />
            <Route path="/my-rsvps" element={<Guard><MyRSVPs /></Guard>} />
            <Route path="/sertifikat-saya" element={<Guard><SertifikatSaya /></Guard>} />
            <Route path="/saved" element={<Guard><SavedEvents /></Guard>} />
            <Route path="/profile" element={<Guard><Profile /></Guard>} />
            <Route path="/notifications" element={<Guard><Notifications /></Guard>} />
            <Route path="/dashboard" element={<Guard allowedRoles={['admin', 'panitia']}><Dashboard /></Guard>} />
            {/* Tanpa batas peran: petugas event bisa akun peserta biasa. Halamannya memeriksa tugas, dan database yang menolak. */}
            <Route path="/event/:id/scanner" element={<Guard><TicketScanner /></Guard>} />
            <Route path="/checkout/:eventId" element={<Guard><CheckOutMandiri /></Guard>} />
            <Route path="/event/:id/analytics" element={<Guard allowedRoles={['admin', 'panitia']}><EventAnalytics /></Guard>} />
            <Route path="/event/:id/sertifikat" element={<Guard allowedRoles={['admin', 'panitia']}><SertifikatEvent /></Guard>} />
            <Route path="/event/:id/voucher" element={<Guard allowedRoles={['admin', 'panitia']}><VoucherEvent /></Guard>} />
            <Route path="/event/:id/tunai" element={<Guard><KasirTunai /></Guard>} />
            <Route path="/event/:id/petugas" element={<Guard allowedRoles={['admin', 'panitia']}><TimPetugas /></Guard>} />

            {/* Panitia / Admin only */}
            <Route
              path="/create-event"
              element={
                <Guard allowedRoles={['admin', 'panitia']}>
                  <CreateEvent />
                </Guard>
              }
            />
            <Route
              path="/edit-event/:id"
              element={
                <Guard allowedRoles={['admin', 'panitia']}>
                  <CreateEvent />
                </Guard>
              }
            />
          </Route>
          </Route>

          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
        </BatasGalat>
        </Suspense>
        </ToastProvider>
      </AuthProvider>
    </Router>
  );
}
