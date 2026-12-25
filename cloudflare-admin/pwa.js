const header = document.querySelector('header');
let installPrompt = null;

if (header) {
  const button = document.createElement('button');
  button.className = 'ib';
  button.id = 'admin-install';
  button.type = 'button';
  button.textContent = '↓';
  button.setAttribute('aria-label', 'Install SCALPIN ADMIN');
  button.title = 'Install SCALPIN ADMIN';
  header.append(button);

  const isStandalone =
    window.matchMedia('(display-mode: standalone)').matches ||
    navigator.standalone === true;
  button.hidden = isStandalone;

  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault();
    installPrompt = event;
  });

  window.addEventListener('appinstalled', () => {
    installPrompt = null;
    button.hidden = true;
  });

  button.addEventListener('click', async () => {
    if (installPrompt) {
      try {
        await installPrompt.prompt();
        const choice = await installPrompt.userChoice;
        if (choice.outcome === 'accepted') {
          button.hidden = true;
        }
      } catch (error) {
        console.error('Could not open the Admin install prompt:', error);
        alert('Use your browser menu to install or add SCALPIN ADMIN to your home screen.');
      } finally {
        installPrompt = null;
      }
      return;
    }

    const isAppleMobile =
      /iPhone|iPad|iPod/.test(navigator.userAgent) ||
      (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);

    if (isAppleMobile) {
      alert('In Safari, tap Share, then choose Add to Home Screen.');
      return;
    }

    alert('Use your browser menu to install SCALPIN ADMIN or add it to your home screen.');
  });
} else {
  console.error('Could not add the Admin install button: page header not found.');
}

if ('serviceWorker' in navigator && /^https?:$/.test(location.protocol)) {
  navigator.serviceWorker.register('/sw.js').catch(error => {
    console.error('Admin service worker registration failed:', error);
  });
}
