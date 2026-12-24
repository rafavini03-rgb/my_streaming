import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app.dart';
import '../core/config.dart';
import '../core/models.dart';
import 'theme.dart';

/// Botão que mostra andamento e, se der errado, o motivo.
class ActionButton extends StatefulWidget {
  final String label;
  final Future<void> Function() onPressed;
  final IconData? icon;
  final bool outlined;
  const ActionButton(this.label, this.onPressed, {super.key, this.icon, this.outlined = false});
  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _busy = false;
  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed();
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final child = _busy
        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
        : Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.icon != null) ...[Icon(widget.icon, size: 22), const SizedBox(width: 8)],
            Flexible(child: Text(widget.label, textAlign: TextAlign.center)),
          ]);
    final f = _busy ? null : _run;
    return widget.outlined ? OutlinedButton(onPressed: f, child: child) : FilledButton(onPressed: f, child: child);
  }
}

/// Liga este aparelho ao acervo. Aparece uma vez, a partir da tela de login.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});
  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final code = TextEditingController(), project = TextEditingController(), key = TextEditingController();
  bool owner = false;

  Future<void> _save() async {
    final c = owner
        ? AppConfig.parse(project.text) ?? (project.text.trim().isEmpty || key.text.trim().isEmpty ? null : AppConfig(project.text.trim(), key.text.trim()))
        : AppConfig.parse(code.text);
    if (c == null) return toast(context, owner ? 'Preencha os dois campos.' : 'Este código não é válido. Copie de novo, inteiro.');
    final nav = Navigator.of(context);
    await app.saveConfig(c);
    nav.pop();
  }

  @override
  Widget build(BuildContext context) => FormPage(back: true, children: [
        const Text('Ligar ao acervo', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        const Text('Só é preciso uma vez neste aparelho. Depois, você entra com e-mail e senha.', style: TextStyle(color: muted)),
        const SizedBox(height: 20),
        SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [ButtonSegment(value: false, label: Text('Tenho um código')), ButtonSegment(value: true, label: Text('O acervo é meu'))],
            selected: {owner},
            onSelectionChanged: (v) => setState(() => owner = v.first)),
        const SizedBox(height: 20),
        if (!owner) ...[
          TextField(controller: code, decoration: const InputDecoration(labelText: 'Código de convite'), onSubmitted: (_) => _save()),
          const SizedBox(height: 8),
          const Text('O dono do acervo copia este código no app dele, no menu do perfil, em Contas.', style: TextStyle(color: muted)),
        ] else ...[
          TextField(controller: project, decoration: const InputDecoration(labelText: 'ID do projeto (projectId)')),
          const SizedBox(height: 12),
          TextField(controller: key, decoration: const InputDecoration(labelText: 'Chave da Web (apiKey)')),
          const SizedBox(height: 8),
          const Text('Os dois aparecem no Firebase, em Configurações do projeto, Seus apps.', style: TextStyle(color: muted)),
        ],
        const SizedBox(height: 20),
        ActionButton('Continuar', _save),
      ]);
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController(), pass = TextEditingController();
  bool create = false, show = false;

  /// Sem o acervo ligado não há onde entrar; pede isso antes e segue.
  Future<bool> _connected() async {
    if (app.config == null) await Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectPage()));
    return app.config != null;
  }

  Future<void> _submit() async {
    if (!email.text.contains('@')) return toast(context, 'Digite seu e-mail.');
    if (pass.text.length < 6) return toast(context, 'A senha tem pelo menos 6 letras ou números.');
    if (await _connected()) await app.login(email.text, pass.text, create: create);
  }

  Future<void> _google() async {
    try {
      if (await _connected()) await app.loginWithGoogle((u) => launchUrl(u, mode: LaunchMode.externalApplication));
    } on FormatException {
      if (mounted) toast(context, 'Não achei um navegador neste aparelho. Entre com e-mail e senha.');
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    }
  }

  @override
  void dispose() {
    app.googleLogin?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: app, builder: (context, _) => _form(context));

  Widget _form(BuildContext context) => FormPage(children: [
        const Center(child: Brand(size: 48)),
        const SizedBox(height: 32),
        Text(create ? 'Criar conta' : 'Entrar', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
        const SizedBox(height: 16),
        AutofillGroup(
          child: Column(children: [
            TextField(controller: email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.email], textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: 'E-mail')),
            const SizedBox(height: 12),
            TextField(
                controller: pass,
                obscureText: !show,
                autofillHints: [create ? AutofillHints.newPassword : AutofillHints.password],
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                    labelText: create ? 'Crie uma senha' : 'Senha',
                    helperText: create ? 'Pelo menos 6 letras ou números' : null,
                    suffixIcon: IconButton(tooltip: show ? 'Esconder senha' : 'Mostrar senha', icon: Icon(show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => show = !show)))),
          ]),
        ),
        const SizedBox(height: 16),
        ActionButton(create ? 'Criar conta' : 'Entrar', _submit),
        const SizedBox(height: 20),
        const Row(children: [Expanded(child: Divider()), Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('ou', style: TextStyle(color: muted))), Expanded(child: Divider())]),
        const SizedBox(height: 20),
        if (app.googleLogin == null)
          OutlinedButton.icon(onPressed: _google, icon: const GoogleMark(), label: const Text('Entrar com o Google'))
        else ...[
          const Text('Continue no navegador que abriu. O app entra sozinho quando você terminar.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
          TextButton(onPressed: app.googleLogin!.cancel, child: const Text('Cancelar')),
        ],
        const SizedBox(height: 12),
        TextButton(onPressed: () => setState(() => create = !create), child: Text(create ? 'Já tenho conta' : 'Criar uma conta')),
        if (!create)
          TextButton(
              onPressed: () async {
                if (!email.text.contains('@')) return toast(context, 'Digite seu e-mail acima primeiro.');
                if (!await _connected()) return;
                try {
                  await app.auth!.resetPassword(email.text.trim());
                  if (context.mounted) toast(context, 'Enviamos um link para trocar a senha.');
                } catch (e) {
                  if (context.mounted) toast(context, friendly(e));
                }
              },
              child: const Text('Esqueci a senha')),
        if (app.config == null) ...[
          const SizedBox(height: 16),
          const Text('Primeiro uso neste aparelho? O app vai pedir o código do acervo uma vez.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
          TextButton(onPressed: _connected, child: const Text('Informar o código agora')),
        ] else if (AppConfig.builtin == null)
          TextButton(onPressed: app.forgetConfig, child: const Text('Usar outro código de convite', style: TextStyle(color: muted))),
      ]);
}

class VerifyPage extends StatelessWidget {
  const VerifyPage({super.key});
  @override
  Widget build(BuildContext context) => FormPage(children: [
        const Icon(Icons.mark_email_unread_outlined, size: 56, color: accent),
        const SizedBox(height: 16),
        const Text('Confirme seu e-mail', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text('Abra o link que enviamos para ${app.email}. Se não achar, olhe a caixa de spam.', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
        const SizedBox(height: 24),
        ActionButton('Já confirmei', () async {
          await app.enter();
          if (app.stage == Stage.verify && context.mounted) toast(context, 'O e-mail ainda não foi confirmado.');
        }),
        const SizedBox(height: 8),
        ActionButton('Enviar de novo', () async {
          await app.auth!.sendVerification();
          if (context.mounted) toast(context, 'E-mail enviado.');
        }, outlined: true),
        TextButton(onPressed: app.signOut, child: const Text('Sair')),
      ]);
}

class WaitingPage extends StatelessWidget {
  const WaitingPage({super.key});
  @override
  Widget build(BuildContext context) => FormPage(children: [
        const Icon(Icons.lock_clock_outlined, size: 56, color: accent),
        const SizedBox(height: 16),
        const Text('Falta liberar sua conta', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text('Peça para quem cuida do acervo liberar ${app.email}.', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
        const SizedBox(height: 24),
        ActionButton('Tentar de novo', () async {
          await app.enter();
          if (app.stage == Stage.waiting && context.mounted) toast(context, 'A conta ainda não foi liberada.');
        }),
        TextButton(onPressed: app.signOut, child: const Text('Sair')),
      ]);
}

class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key});
  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  bool editing = false;
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: app, builder: _page);

  Widget _page(BuildContext context, Widget? _) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(children: [
                Text(app.profiles.isEmpty ? 'Crie o primeiro perfil' : 'Quem está assistindo?', textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w500)),
                const SizedBox(height: 32),
                Wrap(spacing: 20, runSpacing: 24, alignment: WrapAlignment.center, children: [
                  for (final p in app.profiles)
                    SizedBox(
                      width: 112,
                      child: Column(children: [
                        Tappable(
                          label: editing ? 'Editar ${p.name}' : p.name,
                          onTap: () => editing ? editProfile(context, p) : app.selectProfile(p),
                          child: Stack(alignment: Alignment.center, children: [
                            ProfileAvatar(p, size: 112),
                            if (editing) Container(width: 112, height: 112, color: Colors.black54, child: const Icon(Icons.edit, size: 36)),
                          ]),
                        ),
                        const SizedBox(height: 10),
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
                        if (p.kids) const Text('Infantil', style: TextStyle(color: muted, fontSize: 13)),
                      ]),
                    ),
                  if (!app.offline && app.profiles.length < 8)
                    SizedBox(
                      width: 112,
                      child: Column(children: [
                        Tappable(label: 'Novo perfil', onTap: () => editProfile(context, null), child: Container(width: 112, height: 112, color: panel, child: const Icon(Icons.add, size: 48, color: muted))),
                        const SizedBox(height: 10),
                        const Text('Novo perfil', style: TextStyle(fontSize: 16, color: muted)),
                      ]),
                    ),
                ]),
                const SizedBox(height: 32),
                if (app.profiles.isNotEmpty && !app.offline)
                  OutlinedButton(onPressed: () => setState(() => editing = !editing), child: Text(editing ? 'Pronto' : 'Gerenciar perfis')),
                TextButton(onPressed: () async {
                  if (await confirmLeave(context)) await app.signOut();
                }, child: Text('Sair de ${app.email}', style: const TextStyle(color: muted))),
              ]),
            ),
          ),
        ),
      );
}

Future<void> editProfile(BuildContext context, Profile? p) => showDialog(context: context, builder: (_) => _ProfileDialog(p));

class _ProfileDialog extends StatefulWidget {
  final Profile? p;
  const _ProfileDialog(this.p);
  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final name = TextEditingController(text: widget.p?.name);
  late int color = widget.p?.color ?? app.profiles.length % profileColors.length;
  late bool kids = widget.p?.kids ?? false;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.p == null ? 'Novo perfil' : 'Editar perfil'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, autofocus: true, maxLength: 20, decoration: const InputDecoration(labelText: 'Nome', counterText: '')),
              const SizedBox(height: 16),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (var i = 0; i < profileColors.length; i++)
                  InkWell(
                    onTap: () => setState(() => color = i),
                    child: Semantics(
                      label: 'Cor ${i + 1}',
                      selected: color == i,
                      child: Container(width: 44, height: 44, decoration: BoxDecoration(color: profileColors[i], borderRadius: BorderRadius.circular(6), border: color == i ? Border.all(color: Colors.white, width: 3) : null)),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Perfil infantil'),
                  subtitle: const Text('Mostra só títulos de Família e Kids e os da pasta Infantil'),
                  value: kids,
                  onChanged: (v) => setState(() => kids = v)),
            ]),
          ),
        ),
        actions: [
          if (widget.p != null)
            TextButton(
                onPressed: () async {
                  final ok = await confirm(context, 'Excluir ${widget.p!.name}?', 'O progresso, os favoritos e as listas deste perfil serão apagados.', 'Excluir');
                  if (!ok) return;
                  await app.deleteProfile(widget.p!.id);
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Excluir')),
          ActionButton('Salvar', () async {
            if (name.text.trim().isEmpty) return toast(context, 'Dê um nome ao perfil.');
            await app.saveProfile(widget.p?.id, name.text.trim(), color, kids);
            if (context.mounted) Navigator.pop(context);
          }),
        ],
      );
}

/// Sair apaga os vídeos baixados, então avisa antes quando há algum.
Future<bool> confirmLeave(BuildContext context) async =>
    app.downloads.items.isEmpty || await confirm(context, 'Sair da conta?', 'Os vídeos baixados neste aparelho serão apagados.', 'Sair');

Future<bool> confirm(BuildContext context, String title, String text, String action) async =>
    await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: Text(title), content: Text(text), actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
            ])) ??
    false;
