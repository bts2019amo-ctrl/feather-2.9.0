const form = document.querySelector('#upload-form');
const tokenInput = document.querySelector('#upload-token');
const ipaInput = document.querySelector('#ipa-file');
const uploadButton = document.querySelector('#upload-button');
const uploadStatus = document.querySelector('#upload-status');
const currentApp = document.querySelector('#current-app');
const downloadLink = document.querySelector('#download-link');

function formatBytes(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return 'Tamanho indisponível';
  const units = ['B', 'KB', 'MB', 'GB'];
  let value = bytes;
  let unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  return `${value.toFixed(unit === 0 ? 0 : 1)} ${units[unit]}`;
}

function addLine(parent, text, className = 'details') {
  const line = document.createElement('p');
  line.className = className;
  line.textContent = text;
  parent.append(line);
}

async function loadCurrentIPA() {
  currentApp.replaceChildren();
  addLine(currentApp, 'Verificando publicação…');
  downloadLink.hidden = true;

  try {
    const response = await fetch('/api/latest', { cache: 'no-store' });
    if (response.status === 404) {
      currentApp.replaceChildren();
      addLine(currentApp, 'Nenhuma IPA foi publicada ainda. Envie a primeira versão autenticando abaixo.');
      return;
    }
    if (!response.ok) throw new Error('Não foi possível consultar a publicação.');

    const manifest = await response.json();
    currentApp.replaceChildren();
    addLine(currentApp, `${manifest.appName} ${manifest.appVersion}`.trim(), 'app-title');
    addLine(currentApp, `Bundle ID: ${manifest.bundleIdentifier}`);
    addLine(currentApp, `${formatBytes(manifest.sizeBytes)} · SHA-256 ${manifest.sha256}`);
    addLine(currentApp, `Enviada em ${new Date(manifest.updatedAt).toLocaleString('pt-BR')}`);
    downloadLink.hidden = false;
  } catch (error) {
    currentApp.replaceChildren();
    addLine(currentApp, error.message || 'Falha de conexão. Tente novamente.');
  }
}

form.addEventListener('submit', async (event) => {
  event.preventDefault();
  uploadStatus.textContent = '';
  uploadStatus.classList.remove('error');

  const token = tokenInput.value.trim();
  const file = ipaInput.files?.[0];
  if (!token || !file) {
    uploadStatus.textContent = 'Informe o token e escolha uma IPA.';
    uploadStatus.classList.add('error');
    return;
  }

  const data = new FormData();
  data.append('ipa', file, file.name);
  uploadButton.disabled = true;
  uploadButton.querySelector('span').textContent = 'Validando e enviando…';

  try {
    const response = await fetch('/api/admin/upload', {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}` },
      body: data,
    });
    const result = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(result.error || `Falha no envio (${response.status}).`);

    uploadStatus.textContent = 'IPA publicada. O app já pode baixar esta versão.';
    tokenInput.value = '';
    ipaInput.value = '';
    await loadCurrentIPA();
  } catch (error) {
    uploadStatus.textContent = error.message || 'Não foi possível publicar a IPA.';
    uploadStatus.classList.add('error');
  } finally {
    uploadButton.disabled = false;
    uploadButton.querySelector('span').textContent = 'Publicar IPA';
  }
});

loadCurrentIPA();
