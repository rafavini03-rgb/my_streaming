// Página que o app abre no navegador para entrar com o Google. O Firebase
// cuida do login; daqui sai só a sessão, para o servidor local do app.
// Para gerar assets/entrar.js, veja o README.
import { initializeApp } from 'firebase/app';
import { initializeAuth, inMemoryPersistence, browserPopupRedirectResolver, connectAuthEmulator, GoogleAuthProvider, signInWithPopup } from 'firebase/auth';

const cfg = JSON.parse(document.getElementById('cfg').textContent);
const auth = initializeAuth(initializeApp({ apiKey: cfg.apiKey, projectId: cfg.projectId, authDomain: `${cfg.projectId}.firebaseapp.com` }),
  { persistence: inMemoryPersistence, popupRedirectResolver: browserPopupRedirectResolver });
if (cfg.emulator) connectAuthEmulator(auth, cfg.emulator, { disableWarnings: true });
auth.languageCode = 'pt-BR';

const button = document.getElementById('go'), msg = document.getElementById('msg'), back = document.getElementById('back');
const errors = {
  'auth/popup-blocked': 'O navegador bloqueou a janela do Google. Permita janelas pop-up e toque de novo.',
  'auth/popup-closed-by-user': 'A janela do Google foi fechada. Toque de novo para entrar.',
  'auth/cancelled-popup-request': 'Toque de novo para entrar.',
  'auth/network-request-failed': 'Sem conexão. Confira a internet e toque de novo.',
  'auth/operation-not-allowed': 'O login com Google não está ativo no Firebase deste acervo.',
  'auth/web-storage-unsupported': 'Este navegador bloqueia o login. Saia da aba anônima ou use o Chrome.',
  'auth/user-disabled': 'Esta conta foi desativada.',
};

button.addEventListener('click', async () => {
  button.disabled = true;
  msg.textContent = 'Escolha sua conta na janela do Google.';
  try {
    const google = new GoogleAuthProvider();
    google.setCustomParameters({ prompt: 'select_account' });
    const { user } = await signInWithPopup(auth, google);
    button.hidden = true;
    msg.textContent = 'Conta confirmada. Volte ao app.';
    // No Android o app pode estar pausado até a pessoa voltar para ele; o
    // pedido fica esperando e é respondido nessa hora.
    const sent = fetch(location.pathname, { method: 'POST', keepalive: true, body: JSON.stringify({ uid: user.uid, email: user.email, refreshToken: user.refreshToken }) });
    if (/Android/.test(navigator.userAgent)) {
      back.hidden = false;
      location.href = back.href;
    }
    const r = await sent;
    msg.textContent = r.ok ? 'Pronto, você entrou. Pode fechar esta página e voltar ao app.' : 'Este pedido venceu. Volte ao app e toque em Entrar com o Google de novo.';
  } catch (e) {
    button.hidden = false;
    button.disabled = false;
    back.hidden = true;
    msg.textContent = errors[e.code] ?? `Não consegui entrar${e.code ? ` (${e.code})` : '. Volte ao app e tente de novo'}.`;
  }
});
button.disabled = false;
