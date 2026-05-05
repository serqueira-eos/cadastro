import 'dart:io';
import 'dart:convert';                                          // ← utf8
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';                        // ← TextInputFormatter
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'dart:io';

void main() {
  // FFI apenas para desktop — Android/iOS usam sqflite nativo
  if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  runApp(const MeuApp());
}

// ─── App Root ────────────────────────────────────────────────────────────────

class MeuApp extends StatelessWidget {
  const MeuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Cadastro de Pessoas',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          filled: true,
        ),
      ),
      home: const TelaCadastro(),
    );
  }
}

// ─── Model ───────────────────────────────────────────────────────────────────

class Pessoa {
  final int? id;
  final String nome;
  final int idade;
  final String cpf;

  const Pessoa({
    this.id,
    required this.nome,
    required this.idade,
    required this.cpf,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'nome': nome,
        'idade': idade,
        'cpf': cpf,
      };

  factory Pessoa.fromMap(Map<String, dynamic> map) => Pessoa(
        id: map['id'] as int?,
        nome: map['nome'] as String,
        idade: map['idade'] as int,
        cpf: map['cpf'] as String? ?? '',
      );
}

// ─── Database ─────────────────────────────────────────────────────────────────

class DatabaseHelper {
  static Database? _database;

  Future<Database> get database async {
    _database ??= await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'pessoas_v2.db');

    return openDatabase(
      path,
      version: 2,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE pessoas (
          id    INTEGER PRIMARY KEY AUTOINCREMENT,
          nome  TEXT    NOT NULL,
          idade INTEGER NOT NULL,
          cpf   TEXT    NOT NULL DEFAULT ''
        )
      '''),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute("ALTER TABLE pessoas ADD COLUMN cpf TEXT NOT NULL DEFAULT ''");
        }
      },
    );
  }

  Future<int> inserir(Pessoa pessoa) async {
    final db = await database;
    final map = pessoa.toMap()..remove('id');
    return db.insert('pessoas', map);
  }

  Future<int> atualizar(Pessoa pessoa) async {
    final db = await database;
    return db.update('pessoas', pessoa.toMap(), where: 'id = ?', whereArgs: [pessoa.id]);
  }

  Future<List<Pessoa>> listar({String? busca}) async {
    final db = await database;
    if (busca != null && busca.isNotEmpty) {
      final termo = '%$busca%';
      final maps = await db.query(
        'pessoas',
        where: 'nome LIKE ? OR cpf LIKE ?',
        whereArgs: [termo, termo],
        orderBy: 'nome ASC',
      );
      return maps.map(Pessoa.fromMap).toList();
    }
    final maps = await db.query('pessoas', orderBy: 'nome ASC');
    return maps.map(Pessoa.fromMap).toList();
  }

  Future<int> excluir(int id) async {
    final db = await database;
    return db.delete('pessoas', where: 'id = ?', whereArgs: [id]);
  }
}

// ─── CPF Utils ────────────────────────────────────────────────────────────────

class CpfUtils {
  /// Formata string de 11 dígitos → "000.000.000-00"
  static String formatar(String digits) {
    final d = digits.replaceAll(RegExp(r'\D'), '');
    if (d.length != 11) return digits;
    return '${d.substring(0, 3)}.${d.substring(3, 6)}.${d.substring(6, 9)}-${d.substring(9)}';
  }

  /// Remove formatação
  static String limpar(String cpf) => cpf.replaceAll(RegExp(r'\D'), '');

  /// Valida CPF
  static bool validar(String cpf) {
    final d = limpar(cpf);
    if (d.length != 11) return false;
    if (RegExp(r'^(\d)\1{10}$').hasMatch(d)) return false;

    int soma = 0;
    for (int i = 0; i < 9; i++) soma += int.parse(d[i]) * (10 - i);
    int r1 = (soma * 10) % 11;
    if (r1 == 10 || r1 == 11) r1 = 0;
    if (r1 != int.parse(d[9])) return false;

    soma = 0;
    for (int i = 0; i < 10; i++) soma += int.parse(d[i]) * (11 - i);
    int r2 = (soma * 10) % 11;
    if (r2 == 10 || r2 == 11) r2 = 0;
    return r2 == int.parse(d[10]);
  }
}

// ─── CPF Input Formatter ──────────────────────────────────────────────────────


class CpfInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final limited = digits.length > 11 ? digits.substring(0, 11) : digits;

    final buffer = StringBuffer();
    for (int i = 0; i < limited.length; i++) {
      if (i == 3 || i == 6) buffer.write('.');
      if (i == 9) buffer.write('-');
      buffer.write(limited[i]);
    }

    final formatted = buffer.toString();
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

// ─── CSV Export ───────────────────────────────────────────────────────────────

class CsvExporter {
  static Future<String> exportar(List<Pessoa> pessoas) async {
    final buffer = StringBuffer();
    buffer.writeln('ID,Nome,Idade,CPF');

    for (final p in pessoas) {
      final nome = '"${p.nome.replaceAll('"', '""')}"';
      buffer.writeln('${p.id},$nome,${p.idade},${CpfUtils.formatar(p.cpf)}');
    }

    final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final file = File(p.join(dir.path, 'cadastro_pessoas_$timestamp.csv'));
    await file.writeAsString(buffer.toString(), encoding: utf8);
    return file.path;
  }
}

// ─── Screen ───────────────────────────────────────────────────────────────────

class TelaCadastro extends StatefulWidget {
  const TelaCadastro({super.key});

  @override
  State<TelaCadastro> createState() => _TelaCadastroState();
}

class _TelaCadastroState extends State<TelaCadastro> {
  final _formKey = GlobalKey<FormState>();
  final _nomeController = TextEditingController();
  final _idadeController = TextEditingController();
  final _cpfController = TextEditingController();
  final _buscaController = TextEditingController();
  final _db = DatabaseHelper();

  List<Pessoa> _pessoas = [];
  bool _carregando = false;
  bool _exportando = false;
  Pessoa? _editando;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _nomeController.dispose();
    _idadeController.dispose();
    _cpfController.dispose();
    _buscaController.dispose();
    super.dispose();
  }

  // ── Data ────────────────────────────────────────────────────────────────────

  Future<void> _carregar({String? busca}) async {
    setState(() => _carregando = true);
    try {
      final lista = await _db.listar(busca: busca);
      setState(() => _pessoas = lista);
    } catch (e) {
      _snack('Erro ao carregar: $e', erro: true);
    } finally {
      setState(() => _carregando = false);
    }
  }

  Future<void> _salvar() async {
    if (!_formKey.currentState!.validate()) return;

    final nome = _nomeController.text.trim();
    final idade = int.parse(_idadeController.text.trim());
    final cpf = CpfUtils.limpar(_cpfController.text);

    try {
      if (_editando == null) {
        await _db.inserir(Pessoa(nome: nome, idade: idade, cpf: cpf));
        _snack('✅ Cadastro salvo!');
      } else {
        await _db.atualizar(Pessoa(id: _editando!.id, nome: nome, idade: idade, cpf: cpf));
        _snack('✏️ Cadastro atualizado!');
      }
      _limparFormulario();
      await _carregar(busca: _buscaController.text);
    } catch (e) {
      _snack('Erro ao salvar: $e', erro: true);
    }
  }

  Future<void> _excluir(Pessoa pessoa) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Confirmar exclusão'),
        content: Text('Deseja excluir "${pessoa.nome}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmar != true) return;
    await _db.excluir(pessoa.id!);
    if (_editando?.id == pessoa.id) _limparFormulario();
    await _carregar(busca: _buscaController.text);
    _snack('🗑️ "${pessoa.nome}" excluído');
  }

  Future<void> _exportarCsv() async {
    if (_pessoas.isEmpty) {
      _snack('Nenhum cadastro para exportar', erro: true);
      return;
    }
    setState(() => _exportando = true);
    try {
      // Exporta TODOS os cadastros (não só os filtrados)
      final todos = await _db.listar();
      final caminho = await CsvExporter.exportar(todos);
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.check_circle, color: Colors.green),
              SizedBox(width: 8),
              Text('CSV exportado!'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Arquivo salvo em:'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  caminho,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(height: 8),
              Text('${todos.length} registro(s) exportado(s)',
                  style: const TextStyle(color: Colors.grey)),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } catch (e) {
      _snack('Erro ao exportar: $e', erro: true);
    } finally {
      setState(() => _exportando = false);
    }
  }

  void _iniciarEdicao(Pessoa pessoa) {
    setState(() {
      _editando = pessoa;
      _nomeController.text = pessoa.nome;
      _idadeController.text = pessoa.idade.toString();
      _cpfController.text = CpfUtils.formatar(pessoa.cpf);
    });
  }

  void _limparFormulario() {
    setState(() => _editando = null);
    _nomeController.clear();
    _idadeController.clear();
    _cpfController.clear();
    _formKey.currentState?.reset();
  }

  void _snack(String msg, {bool erro = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: erro ? Colors.red : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ── Validators ──────────────────────────────────────────────────────────────

  String? _validarNome(String? v) {
    if (v == null || v.trim().isEmpty) return 'Informe o nome';
    if (v.trim().length < 2) return 'Nome muito curto';
    return null;
  }

  String? _validarIdade(String? v) {
    if (v == null || v.trim().isEmpty) return 'Informe a idade';
    final n = int.tryParse(v.trim());
    if (n == null) return 'Apenas números';
    if (n <= 0 || n > 130) return 'Idade inválida (1–130)';
    return null;
  }

  String? _validarCpf(String? v) {
    if (v == null || v.trim().isEmpty) return 'Informe o CPF';
    if (!CpfUtils.validar(v)) return 'CPF inválido';
    return null;
  }

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final editando = _editando != null;

    return Scaffold(
      backgroundColor: cs.surfaceVariant.withOpacity(0.3),
      appBar: AppBar(
        title: const Text('Cadastro de Pessoas'),
        centerTitle: true,
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        elevation: 2,
        actions: [
          // Botão exportar CSV
          _exportando
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  ),
                )
              : IconButton(
                  tooltip: 'Exportar CSV',
                  icon: const Icon(Icons.download),
                  onPressed: _exportarCsv,
                ),
          if (editando)
            IconButton(
              tooltip: 'Cancelar edição',
              icon: const Icon(Icons.close),
              onPressed: _limparFormulario,
            ),
        ],
      ),
      body: Column(
        children: [
          // ── Formulário ────────────────────────────────────────────────────
          Card(
            margin: const EdgeInsets.all(16),
            elevation: 3,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      editando ? '✏️ Editando: ${_editando!.nome}' : '➕ Novo cadastro',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: editando ? cs.tertiary : cs.primary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _nomeController,
                      validator: _validarNome,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Nome completo',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        // Idade
                        Expanded(
                          flex: 2,
                          child: TextFormField(
                            controller: _idadeController,
                            validator: _validarIdade,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Idade',
                              prefixIcon: Icon(Icons.cake_outlined),
                              suffixText: 'anos',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // CPF
                        Expanded(
                          flex: 3,
                          child: TextFormField(
                            controller: _cpfController,
                            validator: _validarCpf,
                            keyboardType: TextInputType.number,
                            inputFormatters: [CpfInputFormatter()],
                            decoration: const InputDecoration(
                              labelText: 'CPF',
                              prefixIcon: Icon(Icons.badge_outlined),
                              hintText: '000.000.000-00',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        if (editando) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _limparFormulario,
                              icon: const Icon(Icons.cancel_outlined),
                              label: const Text('Cancelar'),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            onPressed: _salvar,
                            icon: Icon(editando ? Icons.save : Icons.person_add),
                            label: Text(editando ? 'ATUALIZAR' : 'SALVAR'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Busca ─────────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _buscaController,
              onChanged: (v) => _carregar(busca: v),
              decoration: InputDecoration(
                hintText: 'Buscar por nome ou CPF...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _buscaController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _buscaController.clear();
                          _carregar();
                        },
                      )
                    : null,
                isDense: true,
              ),
            ),
          ),

          const SizedBox(height: 10),

          // ── Cabeçalho ─────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  'Cadastros (${_pessoas.length})',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                if (_carregando)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // ── Lista ─────────────────────────────────────────────────────────
          Expanded(
            child: _pessoas.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.people_outline, size: 64, color: cs.outline),
                        const SizedBox(height: 12),
                        Text(
                          _buscaController.text.isEmpty
                              ? 'Nenhum cadastro ainda'
                              : 'Nenhum resultado encontrado',
                          style: TextStyle(color: cs.outline),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: _pessoas.length,
                    itemBuilder: (context, index) => _PessoaCard(
                      pessoa: _pessoas[index],
                      selecionada: _editando?.id == _pessoas[index].id,
                      onEditar: () => _iniciarEdicao(_pessoas[index]),
                      onExcluir: () => _excluir(_pessoas[index]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ─── Card da Pessoa ───────────────────────────────────────────────────────────

class _PessoaCard extends StatelessWidget {
  final Pessoa pessoa;
  final bool selecionada;
  final VoidCallback onEditar;
  final VoidCallback onExcluir;

  const _PessoaCard({
    required this.pessoa,
    required this.selecionada,
    required this.onEditar,
    required this.onExcluir,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: selecionada ? 4 : 1,
      color: selecionada ? cs.tertiaryContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: selecionada
            ? BorderSide(color: cs.tertiary, width: 2)
            : BorderSide.none,
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: selecionada ? cs.tertiary : cs.primaryContainer,
          foregroundColor: selecionada ? cs.onTertiary : cs.onPrimaryContainer,
          child: Text(
            pessoa.nome.isNotEmpty ? pessoa.nome[0].toUpperCase() : '?',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(pessoa.nome, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${pessoa.idade} anos  •  ${CpfUtils.formatar(pessoa.cpf)}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Editar',
              icon: Icon(Icons.edit_outlined, color: cs.primary),
              onPressed: onEditar,
            ),
            IconButton(
              tooltip: 'Excluir',
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: onExcluir,
            ),
          ],
        ),
      ),
    );
  }
}
