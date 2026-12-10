import { app, BrowserWindow, session, shell } from 'electron';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const directory = fileURLToPath(new URL('.', import.meta.url));
let window;
app.commandLine.appendSwitch('disable-background-networking');

async function createWindow() {
  window = new BrowserWindow({
    width: 1320,
    height: 960,
    minWidth: 360,
    minHeight: 640,
    title: 'LOCKED IN',
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      spellcheck: false,
    },
  });
  const owner = window;
  const appFile = pathToFileURL(join(directory, '../index.html')).href;
  const guideFile = pathToFileURL(join(directory, '../guide.html')).href;
  const isGuide = (url) => url.split('#')[0] === guideFile;
  let guideWindow;
  function openOutside(url) {
    try { const target = new URL(url); if (['https:', 'mailto:'].includes(target.protocol)) void shell.openExternal(target.href); } catch {}
  }
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (isGuide(url)) {
      if (!guideWindow || guideWindow.isDestroyed()) {
        guideWindow = new BrowserWindow({
          width: 850, height: 900, minWidth: 360, parent: owner,
          title: 'LOCKED IN — Usage, privacy & terms',
          webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true, spellcheck: false },
        });
        // The offline guide has no preload or AI bridge and cannot navigate to arbitrary files.
        guideWindow.webContents.setWindowOpenHandler(({ url: outside }) => { openOutside(outside); return { action: 'deny' }; });
        guideWindow.webContents.on('will-navigate', (event, destination) => {
          if (isGuide(destination)) return;
          event.preventDefault();
          if (destination === appFile) owner.focus(); else openOutside(destination);
        });
      }
      void guideWindow.loadURL(url); guideWindow.show();
      return { action: 'deny' };
    }
    openOutside(url);
    return { action: 'deny' };
  });
  window.webContents.on('will-navigate', (event, url) => {
    if (url !== appFile) event.preventDefault();
  });
  await window.loadFile(join(directory, '../index.html'));
}

app.whenReady().then(() => {
  // Renderer requests are denied independently of the HTML policy. Clicked outside
  // links are handed to the user's browser/mail app and do not run in this session.
  session.defaultSession.webRequest.onBeforeRequest(
    { urls: ['http://*/*', 'https://*/*', 'ws://*/*', 'wss://*/*'] },
    (_details, callback) => callback({ cancel: true }),
  );
  session.defaultSession.setPermissionRequestHandler((_contents, _permission, callback) => callback(false));
  session.defaultSession.setPermissionCheckHandler(() => false);
  return createWindow();
});
app.on('window-all-closed', () => { if (process.platform !== 'darwin') app.quit(); });
app.on('activate', () => { if (BrowserWindow.getAllWindows().length === 0) void createWindow(); });
