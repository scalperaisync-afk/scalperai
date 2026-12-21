'use strict';

const nativeApp = window.Capacitor?.isNativePlatform?.() === true;
const installButton = document.getElementById('install-app');

if (installButton && !nativeApp) installButton.hidden = false;

if (!nativeApp && 'serviceWorker' in navigator && /^https?:$/.test(location.protocol)) {
  navigator.serviceWorker.register('/sw.js').catch(error => {
    console.error('PWA service worker registration failed:', error);
  });
}

let installPrompt = null;

window.addEventListener('beforeinstallprompt', event => {
  event.preventDefault();
  installPrompt = event;
});

window.addEventListener('appinstalled', () => {
  installPrompt = null;
});

installButton?.addEventListener('click', async () => {
  if (installPrompt) {
    try {
      await installPrompt.prompt();
      await installPrompt.userChoice;
    } catch (error) {
      console.error('PWA install prompt failed:', error);
    } finally {
      installPrompt = null;
    }
    return;
  }

  if (window.matchMedia('(display-mode: standalone)').matches || navigator.standalone === true) {
    alert('SCALPIN EA is already installed on this device.');
    return;
  }

  const isAppleMobile = /iPhone|iPad|iPod/i.test(navigator.userAgent)
    || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (isAppleMobile) {
    alert('To install SCALPIN EA, open this page in Safari, tap Share, then choose Add to Home Screen.');
    return;
  }

  alert('To install SCALPIN EA, open your browser menu and choose Install app or Add to Home screen. In Chrome or Edge on desktop, you can also use the install icon in the address bar.');
});
