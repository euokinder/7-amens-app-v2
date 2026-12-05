// O início do app em espanhol. Os cards são os do HTML (cópia do index.html do
// Brasil); aqui só entram o nome dela, o contato e o prazo do acesso.
// Arquivo só da LATAM.
(async function () {
  const soporte = window.AMENES_CONFIG.soporte;
  document.getElementById('card-ayuda').href = soporte;
  // O link do portão (o que aparece quando a tela demora para abrir): o
  // e-mail, com a mensagem já escrita (sem WhatsApp desde 05/12/2026).
  document.getElementById('ayuda-portao').href = window.AMENES_CONFIG.escribir('Hola, no puedo abrir mi app 7 Amenes de la Madrugada.');
  document.getElementById('salir').addEventListener('click', () => window.AMENES.salir());

  let r;
  try { r = await window.AMENES.retrato(); } catch (erro) { window.AMENES.falhaNoPortao(erro.message); return; }
  if (!r) return;

  const nombre = r.cliente && r.cliente.nombre;
  if (nombre) document.getElementById('saudacao').textContent = `Hola, ${nombre}, ¡que la paz del Señor esté contigo!`;
  if (r.acceso_hasta) document.getElementById('acceso-hasta').textContent = `Tu acceso vale hasta el ${r.acceso_hasta}.`;

  // Os extras (07/11/2026): "DISPONIBLE" para quem tem, "🔒 EXTRA" para quem
  // não tem (js/es/extras.js). Antes de mostrar a tela, para não piscar.
  window.AMENES_EXTRAS.desenharCard(r, 'arcangeles', 'card-arcangeles', '/es-arcangeles');
  window.AMENES_EXTRAS.desenharCard(r, 'cantico', 'card-cantico', '/es-cantico');
  // Las 3 Madrugadas (18/11/2026): o card só aparece para quem comprou.
  window.AMENES_EXTRAS.desenharCardOculto(r, 'tres_madrugadas', 'card-tres-madrugadas');
  window.AMENES_EXTRAS.desenharAviso();

  window.AMENES.mostrarTela();
  window.AMENES_EFECTOS.iniciar();
})();
