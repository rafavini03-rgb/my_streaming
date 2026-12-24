import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/config.dart';
import '../core/drive.dart';
import '../core/firebase.dart' show ApiException;
import 'auth_pages.dart';
import 'theme.dart';

class _Page extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Page(this.title, this.children);
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: children),
          ),
        ),
      );
}

Widget _head(String t, [String? s]) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      if (s != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s, style: const TextStyle(color: muted))),
    ]));

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  late final tmdb = TextEditingController(text: app.tmdbKey);
  final folder = TextEditingController();
  late String sa = app.serviceAccount;
  late List<Map<String, String>> folders = [for (final f in app.folders) {...f}];

  String? get robot {
    try {
      return sa.isEmpty ? null : DriveClient(sa, app.client).email;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickKey() async {
    final r = await FilePicker.pickFiles(type: FileType.any);
    if (r.isEmpty) return;
    try {
      final text = utf8.decode(await r.first.readAsBytes());
      DriveClient(text, app.client);
      setState(() => sa = text);
    } catch (_) {
      if (mounted) toast(context, 'Este não é o arquivo JSON da conta de serviço.');
    }
  }

  Future<void> _save() async {
    if (folder.text.trim().isNotEmpty) {
      final id = DriveClient.folderIdFrom(folder.text);
      if (id == null) throw ApiException(0, 'O link da pasta do Drive não é válido.');
      if (!folders.any((f) => f['id'] == id)) folders.add({'id': id, 'name': ''});
      folder.clear();
    }
    if (folders.isNotEmpty && sa.isEmpty) throw ApiException(0, 'Escolha também o arquivo da conta de serviço.');
    await app.saveLibrary(tmdb: tmdb.text.trim(), sa: sa, drive: folders);
    if (mounted) {
      setState(() => folders = [for (final f in app.folders) {...f}]);
      toast(context, 'Salvo. O catálogo está sendo montado.');
    }
  }

  Future<void> _addHd() async {
    final uri = await FilePicker.pickDirectory(dialogTitle: 'Escolha a pasta com os vídeos');
    if (uri == null) return;
    final path = uri.toFilePath();
    if (app.hdFolders.contains(path)) return;
    await app.setHdFolders([...app.hdFolders, path]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) => _Page('Acervo', [
          Card(
            color: panel,
            child: ListTile(
              leading: app.syncing ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync),
              title: Text(app.syncing ? app.syncStatus : 'O catálogo se atualiza sozinho'),
              subtitle: Text(app.lastSync.isEmpty ? 'A cada 10 minutos, com o app aberto na sua conta' : 'Última busca: ${app.lastSync}', style: const TextStyle(color: muted)),
              trailing: app.syncing ? null : TextButton(onPressed: app.syncLibrary, child: const Text('Buscar agora')),
            ),
          ),
          _head('Capas e informações', 'Chave gratuita do TMDB, que liga cada título ao IMDb.'),
          TextField(controller: tmdb, decoration: const InputDecoration(labelText: 'Chave do TMDB')),
          _head('Google Drive', robot == null ? 'Escolha o arquivo JSON da conta de serviço. O guia mostra como criar.' : 'Compartilhe suas pastas de vídeo com este e-mail, como Leitor:'),
          if (robot != null)
            Row(children: [
              Expanded(child: SelectableText(robot!)),
              IconButton(
                  tooltip: 'Copiar e-mail',
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: robot!));
                    toast(context, 'E-mail copiado.');
                  }),
            ]),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(onPressed: _pickKey, icon: const Icon(Icons.key), label: Text(robot == null ? 'Escolher arquivo JSON' : 'Trocar arquivo'))),
          const SizedBox(height: 12),
          for (final f in folders)
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_shared_outlined),
                title: Text(f['name']!.isEmpty ? f['id']! : f['name']!),
                trailing: IconButton(tooltip: 'Tirar pasta', icon: const Icon(Icons.close), onPressed: () => setState(() => folders.remove(f)))),
          TextField(controller: folder, decoration: const InputDecoration(labelText: 'Link da pasta no Drive')),
          const SizedBox(height: 16),
          ActionButton('Salvar', _save),
          if (app.isPc) ...[
            _head('HD deste computador', 'Os outros aparelhos assistem enquanto este computador estiver ligado, com o app aberto, na mesma rede.'),
            for (final f in app.hdFolders)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(f),
                  trailing: IconButton(tooltip: 'Tirar pasta', icon: const Icon(Icons.close), onPressed: () => app.setHdFolders([for (final x in app.hdFolders) if (x != f) x]))),
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(onPressed: _addHd, icon: const Icon(Icons.create_new_folder_outlined), label: const Text('Adicionar pasta'))),
          ],
        ]),
      );
}

class MembersPage extends StatefulWidget {
  const MembersPage({super.key});
  @override
  State<MembersPage> createState() => _MembersPageState();
}

class _MembersPageState extends State<MembersPage> {
  final email = TextEditingController();
  late Future<List<String>> list = app.members();

  @override
  Widget build(BuildContext context) => _Page('Contas', [
        if (AppConfig.builtin == null) ...[
          _head('Código de convite', 'Envie este código junto com o app. Ele não dá acesso sozinho: só entra quem estiver liberado abaixo.'),
        OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: app.config!.toCode()));
              toast(context, 'Código copiado.');
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copiar código')),
        ],
        _head('E-mails liberados', 'Envie o app para a pessoa e libere o e-mail dela aqui. Depois, ela cria a conta com esse mesmo e-mail.'),
        TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'E-mail da pessoa')),
        const SizedBox(height: 12),
        ActionButton('Liberar', () async {
          if (!email.text.contains('@')) return toast(context, 'Digite um e-mail completo.');
          await app.addMember(email.text);
          email.clear();
          setState(() => list = app.members());
        }),
        const SizedBox(height: 12),
        FutureBuilder(
            future: list,
            builder: (_, s) => s.hasError
                ? Text(friendly(s.error!))
                : !s.hasData
                    ? const Center(child: CircularProgressIndicator())
                    : Column(children: [
                        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.verified_user_outlined), title: Text(app.email), subtitle: const Text('Dono do acervo', style: TextStyle(color: muted))),
                        for (final m in s.data!)
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.person_outline),
                              title: Text(m),
                              trailing: IconButton(
                                  tooltip: 'Retirar acesso',
                                  icon: const Icon(Icons.person_remove_outlined),
                                  onPressed: () async {
                                    if (!await confirm(context, 'Retirar o acesso?', '$m não vai mais conseguir ver o catálogo.', 'Retirar')) return;
                                    await app.removeMember(m);
                                    setState(() => list = app.members());
                                  })),
                      ])),
      ]);
}

class SuggestionsPage extends StatefulWidget {
  const SuggestionsPage({super.key});
  @override
  State<SuggestionsPage> createState() => _SuggestionsPageState();
}

class _SuggestionsPageState extends State<SuggestionsPage> {
  final text = TextEditingController();
  late Future<List<Suggestion>> list = app.suggestions();
  void _reload() => setState(() => list = app.suggestions());

  @override
  Widget build(BuildContext context) => _Page('Sugestões', [
        if (!app.admin) ...[
          TextField(controller: text, maxLines: 4, minLines: 3, maxLength: 1000, decoration: const InputDecoration(labelText: 'O que você quer ver por aqui?', alignLabelWithHint: true)),
          const SizedBox(height: 8),
          ActionButton('Enviar sugestão', () async {
            if (text.text.trim().isEmpty) return toast(context, 'Escreva a sugestão primeiro.');
            await app.sendSuggestion(text.text.trim());
            text.clear();
            if (context.mounted) toast(context, 'Sugestão enviada.');
            _reload();
          }, icon: Icons.send),
          _head('Suas sugestões'),
        ],
        FutureBuilder(
            future: list,
            builder: (_, s) {
              if (s.hasError) return Text(friendly(s.error!));
              if (!s.hasData) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
              if (s.data!.isEmpty) return Text(app.admin ? 'Nenhuma sugestão recebida ainda.' : 'Você ainda não enviou nenhuma.', style: const TextStyle(color: muted));
              return Column(children: [
                for (final x in s.data!)
                  Card(
                    color: panel,
                    child: ListTile(
                      title: Text(x.text),
                      subtitle: Text([if (app.admin) '${x.profile} (${x.email})', x.status].join(' · '), style: TextStyle(color: x.status == 'nova' ? accent : muted)),
                      trailing: app.admin
                          ? PopupMenuButton<String>(
                              tooltip: 'Responder',
                              onSelected: (v) async {
                                v == 'apagar' ? await app.deleteSuggestion(x.id) : await app.answerSuggestion(x.id, v);
                                _reload();
                              },
                              itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'adicionada', child: Text('Marcar como adicionada')),
                                    PopupMenuItem(value: 'em análise', child: Text('Marcar como em análise')),
                                    PopupMenuItem(value: 'não disponível', child: Text('Marcar como não disponível')),
                                    PopupMenuItem(value: 'apagar', child: Text('Apagar')),
                                  ])
                          : null,
                    ),
                  ),
              ]);
            }),
      ]);
}

class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key});
  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  final version = TextEditingController(), android = TextEditingController(), windows = TextEditingController();
  @override
  void initState() {
    super.initState();
    app.publishedUpdate().then((m) {
      version.text = m['version'] as String? ?? app.version;
      android.text = m['android'] as String? ?? '';
      windows.text = m['windows'] as String? ?? '';
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => _Page('Nova versão do app', [
        const Text('Quando houver um instalador novo, coloque aqui o número e os links. Quem estiver com uma versão mais antiga vê um aviso para baixar.', style: TextStyle(color: muted)),
        const SizedBox(height: 16),
        TextField(controller: version, decoration: const InputDecoration(labelText: 'Versão', hintText: '1.1.0')),
        const SizedBox(height: 12),
        TextField(controller: android, decoration: const InputDecoration(labelText: 'Link do instalador Android')),
        const SizedBox(height: 12),
        TextField(controller: windows, decoration: const InputDecoration(labelText: 'Link do instalador Windows')),
        const SizedBox(height: 16),
        ActionButton('Avisar todos', () async {
          if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version.text.trim())) return toast(context, 'Use o formato 1.1.0.');
          await app.publishUpdate(version.text.trim(), android.text.trim(), windows.text.trim());
          if (context.mounted) toast(context, 'Aviso publicado.');
        }),
      ]);
}
