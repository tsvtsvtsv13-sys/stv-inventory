dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'camera_scanner_modal.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const StvInventoryApp());
}

class LocalDbService {
  static final LocalDbService instance = LocalDbService._init();
  static Database? _database;
  LocalDbService._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'stv_inventory.db');
    _database = await openDatabase(path, version: 1, onCreate: _createDB);
    return _database!;
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE scan_results (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id TEXT NOT NULL,
        cell_address TEXT NOT NULL,
        product_code TEXT NOT NULL,
        product_name TEXT NOT NULL,
        barcode TEXT NOT NULL,
        base_quantity REAL NOT NULL,
        bbd_date TEXT,
        series TEXT,
        batch TEXT,
        is_defect INTEGER NOT NULL DEFAULT 0,
        cell_status TEXT NOT NULL DEFAULT 'IN_PROGRESS',
        is_synced INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> upsertScanResult({
    required String taskId,
    required String cellAddress,
    required String productCode,
    required String productName,
    required String barcode,
    required double baseQuantity,
    String? bbdDate,
    String? series,
    String? batch,
    bool isDefect = false,
  }) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    final existing = await db.query(
      'scan_results',
      where: "task_id = ? AND cell_address = ? AND barcode = ? AND COALESCE(bbd_date, '') = ? AND COALESCE(series, '') = ? AND COALESCE(batch, '') = ? AND is_defect = ?",
      whereArgs: [taskId, cellAddress, barcode, bbdDate ?? '', series ?? '', batch ?? '', isDefect ? 1 : 0],
    );

    if (existing.isNotEmpty) {
      final currentQty = (existing.first['base_quantity'] as num).toDouble();
      await db.update('scan_results', {'base_quantity': currentQty + baseQuantity, 'updated_at': now}, where: 'id = ?', whereArgs: [existing.first['id']]);
    } else {
      await db.insert('scan_results', {
        'task_id': taskId, 'cell_address': cellAddress, 'product_code': productCode,
        'product_name': productName, 'barcode': barcode, 'base_quantity': baseQuantity,
        'bbd_date': bbdDate, 'series': series, 'batch': batch,
        'is_defect': isDefect ? 1 : 0, 'cell_status': 'IN_PROGRESS', 'is_synced': 0, 'updated_at': now,
      });
    }
  }

  Future<List<Map<String, dynamic>>> getResultsByCell(String taskId, String cellAddress) async {
    final db = await database;
    return await db.query('scan_results', where: 'task_id = ? AND cell_address = ?', whereArgs: [taskId, cellAddress]);
  }

  Future<void> markCellAsSynced(String taskId, String cellAddress) async {
    final db = await database;
    await db.update('scan_results', {'cell_status': 'REVIEW', 'is_synced': 1}, where: 'task_id = ? AND cell_address = ?', whereArgs: [taskId, cellAddress]);
  }

  Future<void> deleteCellResults(String taskId, String cellAddress) async {
    final db = await database;
    await db.delete('scan_results', where: 'task_id = ? AND cell_address = ?', whereArgs: [taskId, cellAddress]);
  }
}

class StvInventoryApp extends StatelessWidget {
  const StvInventoryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Інвентаризація STV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF007BFF)),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
      home: const SplashScreen(),
    );
  }
}

enum TaskStatus {
  inProgress('В роботі', Color(0xFFC8E6C9), 1),
  isNew('Новий', Colors.white, 2),
  review('Перевірка', Color(0xFFE0E0E0), 3),
  completed('Завершено', Color(0xFFBBDEFB), 4),
  deleted('Видалення', Color(0xFFFFCDD2), 5);

  final String label;
  final Color rowColor;
  final int sortOrder;
  const TaskStatus(this.label, this.rowColor, this.sortOrder);
}

class InventoryTask {
  final String id, number, date, zone;
  TaskStatus status;
  final List<StorageCell> cells;
  InventoryTask({required this.id, required this.number, required this.date, required this.zone, required this.status, required this.cells});
}

class StorageCell {
  final String address, zone;
  TaskStatus status;
  final bool showWmsBalance;
  String? workerName;
  StorageCell({required this.address, required this.zone, required this.status, this.showWmsBalance = true, this.workerName});
}

class ProductUnit {
  final String name, barcode;
  final double coefficientToBase;
  ProductUnit(this.name, this.barcode, this.coefficientToBase);
}

class ProductItem {
  final String code, name;
  final double wmsBalanceBase;
  final List<ProductUnit> units;
  ProductItem({required this.code, required this.name, required this.wmsBalanceBase, required this.units});
}

class MockRepository {
  static String currentUserName = 'Токман С.';
  static final List<InventoryTask> tasks = [
    InventoryTask(id: '1', number: '№ 0001', date: '27.11.2026', zone: 'Зберігання Муроване', status: TaskStatus.inProgress, cells: [
      StorageCell(address: 'A010101', zone: 'Зберігання Муроване', status: TaskStatus.isNew),
      StorageCell(address: 'A010102', zone: 'Зберігання Муроване', status: TaskStatus.isNew),
    ]),
    InventoryTask(id: '2', number: '№ 0002', date: '27.11.2026', zone: 'Зберігання Муроване', status: TaskStatus.isNew, cells: [
      StorageCell(address: 'A010201', zone: 'Зберігання Муроване', status: TaskStatus.isNew),
    ]),
    InventoryTask(id: '3', number: '№ 0003', date: '26.11.2026', zone: 'Зберігання Муроване', status: TaskStatus.review, cells: [
      StorageCell(address: 'A010305', zone: 'Зберігання Муроване', status: TaskStatus.review, workerName: 'Токман С.'),
    ]),
    InventoryTask(id: '4', number: '№ 0004', date: '25.11.2026', zone: 'Зберігання Муроване', status: TaskStatus.completed, cells: []),
    InventoryTask(id: '5', number: '№ 0005', date: '24.11.2026', zone: 'Зберігання Муроване', status: TaskStatus.deleted, cells: []),
  ];

  static final List<ProductItem> products = [
    ProductItem(code: 'A6', name: 'Корм Royal Canin Small Dogs', wmsBalanceBase: 100.0, units: [
      ProductUnit('штука', '4820001', 1.0),
      ProductUnit('ящик (10 шт)', '48200010', 10.0),
      ProductUnit('палета (1000 шт)', '48200011', 1000.0),
    ]),
    ProductItem(code: 'A87', name: 'Пиво Carlsberg Kega', wmsBalanceBase: 50.0, units: [
      ProductUnit('штука', '4820002', 1.0),
      ProductUnit('упаковка (24 шт)', '48200020', 24.0),
    ]),
  ];
}

Future<void> showStvAlert(BuildContext context, String title, String message, {int? autoCloseSeconds}) async {
  Timer? timer;
  if (autoCloseSeconds != null) {
    timer = Timer(Duration(seconds: autoCloseSeconds), () {
      if (Navigator.of(context, rootNavigator: true).canPop()) Navigator.of(context, rootNavigator: true).pop();
    });
  }
  await showDialog(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      content: Text(message),
      actions: [SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ОК')))],
    ),
  );
  timer?.cancel();
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    Timer(const Duration(seconds: 3), () {
      if (mounted) Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const AuthBarcodeScreen()));
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF007BFF),
      body: Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.qr_code_scanner, size: 96, color: Colors.white),
          SizedBox(height: 24),
          Text('Інвентаризація STV', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white)),
          SizedBox(height: 16),
          CircularProgressIndicator(color: Colors.white),
        ]),
      ),
    );
  }
}

class AuthBarcodeScreen extends StatefulWidget {
  const AuthBarcodeScreen({super.key});
  @override
  State<AuthBarcodeScreen> createState() => _AuthBarcodeScreenState();
}

class _AuthBarcodeScreenState extends State<AuthBarcodeScreen> {
  final TextEditingController _barcodeCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  int _failedAttempts = 0;

  Future<void> _submitBarcode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    if (trimmed == '1111') {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('failed_attempts', 0);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const TasksScreen()));
    } else {
      _failedAttempts++;
      _barcodeCtrl.clear();
      if (!mounted) return;
      await showStvAlert(context, 'Попередження', 'Користувача зі штрих-кодом "$trimmed" не знайдено. Спроб: $_failedAttempts/5');
_focusNode.requestFocus();
}
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(title: const Text('Авторизація штрих-код'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: Padding(
padding: const EdgeInsets.all(20),
child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
const Icon(Icons.badge_outlined, size: 72, color: Color(0xFF007BFF)),
const SizedBox(height: 16),
const Text('Відскануйте бейдж камерою або введіть код\n(Тестовий код: 1111)', textAlign: TextAlign.center, style: TextStyle(fontSize: 16)),
const SizedBox(height: 20),
TextField(
controller: _barcodeCtrl,
focusNode: _focusNode,
keyboardType: TextInputType.number,
decoration: InputDecoration(
labelText: 'Штрих-код користувача',
prefixIcon: const Icon(Icons.qr_code),
suffixIcon: IconButton(
icon: const Icon(Icons.camera_alt, color: Color(0xFF007BFF)),
onPressed: () async {
final scanned = await scanBarcodeWithCamera(context, title: 'Сканування бейджа');
if (scanned != null) { _barcodeCtrl.text = scanned; _submitBarcode(scanned); }
},
),
),
onSubmitted: _submitBarcode,
),
const SizedBox(height: 20),
Row(children: [
Expanded(child: FilledButton.icon(onPressed: () => _submitBarcode(_barcodeCtrl.text), icon: const Icon(Icons.login), label: const Text('Вхід'))),
const SizedBox(width: 12),
Expanded(child: OutlinedButton.icon(onPressed: () { _barcodeCtrl.clear(); _focusNode.requestFocus(); }, icon: const Icon(Icons.backspace_outlined), label: const Text('Очистити'))),
]),
]),
),
);
}
}
class TasksScreen extends StatefulWidget {
const TasksScreen({super.key});
@override
State createState() => _TasksScreenState();
}
class _TasksScreenState extends State {
List get _sortedTasks {
final list = List.from(MockRepository.tasks);
list.sort((a, b) => a.status.sortOrder.compareTo(b.status.sortOrder));
return list;
}
@override
Widget build(BuildContext context) {
final tasks = sortedTasks;
return Scaffold(
appBar: AppBar(title: Text('Завдання (${MockRepository.currentUserName})'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: ListView.separated(
itemCount: tasks.length,
separatorBuilder: (, __) => const Divider(height: 1),
itemBuilder: (ctx, i) {
final task = tasks[i];
return Container(
color: task.status.rowColor,
child: ListTile(
title: Text('Завдання ${task.number} від ${task.date}', style: const TextStyle(fontWeight: FontWeight.bold)),
subtitle: Text('Зона: ${task.zone} | Статус: ${task.status.label}'),
trailing: const Icon(Icons.chevron_right),
onTap: () async {
await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CellsScreen(task: task)));
setState(() {});
},
),
);
},
),
);
}
}
class CellsScreen extends StatefulWidget {
final InventoryTask task;
const CellsScreen({super.key, required this.task});
@override
State createState() => _CellsScreenState();
}
class _CellsScreenState extends State {
final TextEditingController _cellInputCtrl = TextEditingController();
final FocusNode _focusNode = FocusNode();
StorageCell? get _recommendedCell {
final free = widget.task.cells.where((c) => c.status == TaskStatus.isNew).toList();
if (free.isEmpty) return null;
free.sort((a, b) => a.address.compareTo(b.address));
return free.first;
}
Future _onCellScanned(String rawCode) async {
final code = rawCode.trim().toUpperCase();
if (code.isEmpty) return;
_cellInputCtrl.clear();
final cellIndex = widget.task.cells.indexWhere((c) => c.address.toUpperCase() == code);
if (cellIndex == -1) {
await showStvAlert(context, 'Помилка', 'Відсканована комірка "$code" відсутня у завданні ${widget.task.number}!');
_focusNode.requestFocus();
return;
}
final cell = widget.task.cells[cellIndex];
if (cell.status == TaskStatus.inProgress || cell.status == TaskStatus.review) {
if (!mounted) return;
await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultScreen(task: widget.task, cell: cell)));
setState(() {});
return;
}
setState(() {
cell.status = TaskStatus.inProgress;
cell.workerName = MockRepository.currentUserName;
if (widget.task.status == TaskStatus.isNew) widget.task.status = TaskStatus.inProgress;
});
if (!mounted) return;
await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductScanScreen(task: widget.task, cell: cell)));
setState(() {});
}
@override
Widget build(BuildContext context) {
final recommended = _recommendedCell;
final workedCells = widget.task.cells.where((c) => c.status != TaskStatus.isNew).toList();
return Scaffold(
appBar: AppBar(title: Text('Комірки (${widget.task.number})'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: Padding(
padding: const EdgeInsets.all(16),
child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
Card(
color: Colors.blue.shade50,
child: Padding(
padding: const EdgeInsets.all(12),
child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
const Text('Рекомендована вільна комірка:', style: TextStyle(fontSize: 13)),
const SizedBox(height: 4),
Text(recommended?.address ?? 'Вільних комірок немає', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF007BFF))),
]),
),
),
const SizedBox(height: 12),
TextField(
controller: _cellInputCtrl,
focusNode: _focusNode,
decoration: InputDecoration(
labelText: 'Штрих-код комірки (напр. A010101)',
prefixIcon: IconButton(
icon: const Icon(Icons.camera_alt, color: Color(0xFF007BFF)),
onPressed: () async {
final scanned = await scanBarcodeWithCamera(context, title: 'Сканування комірки');
if (scanned != null) _onCellScanned(scanned);
},
),
suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: () => _onCellScanned(_cellInputCtrl.text)),
),
onSubmitted: onCellScanned,
),
const SizedBox(height: 16),
const Text('Відпрацьовані / в роботі комірки:', style: TextStyle(fontWeight: FontWeight.bold)),
const SizedBox(height: 8),
Expanded(
child: ListView.builder(
itemCount: workedCells.length,
itemBuilder: (ctx, i) {
final cell = workedCells[i];
return Card(
color: cell.status.rowColor,
child: ListTile(
title: Text('Комірка: ${cell.address}', style: const TextStyle(fontWeight: FontWeight.bold)),
subtitle: Text('Статус: ${cell.status.label}'),
onTap: () async {
await Navigator.of(context).push(MaterialPageRoute(builder: () => ResultScreen(task: widget.task, cell: cell)));
setState(() {});
},
),
);
},
),
),
]),
),
);
}
}
class ProductScanScreen extends StatefulWidget {
final InventoryTask task;
final StorageCell cell;
const ProductScanScreen({super.key, required this.task, required this.cell});
@override
State createState() => _ProductScanScreenState();
}
class _ProductScanScreenState extends State {
final TextEditingController _barcodeCtrl = TextEditingController();
Future _onProductScanned(String rawCode) async {
final code = rawCode.trim();
if (code.isEmpty) return;
_barcodeCtrl.clear();
ProductItem? foundProduct;
ProductUnit? foundUnit;
for (var p in MockRepository.products) {
for (var u in p.units) {
if (u.barcode == code) { foundProduct = p; foundUnit = u; break; }
}
}
if (foundProduct == null || foundUnit == null) {
await showStvAlert(context, 'Попередження', 'Штрих-код товару "$code" не знайдено!');
return;
}
if (!mounted) return;
Navigator.of(context).pushReplacement(MaterialPageRoute(
builder: (_) => QuantityScreen(task: widget.task, cell: widget.cell, product: foundProduct!, scannedUnit: foundUnit!),
));
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(title: Text('Товар | Комірка ${widget.cell.address}'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: Padding(
padding: const EdgeInsets.all(20),
child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
const Text('Відскануйте штрих-код товару камерою\n(Тест: 4820001 або 4820002)', textAlign: TextAlign.center, style: TextStyle(fontSize: 16)),
const SizedBox(height: 20),
TextField(
controller: _barcodeCtrl,
keyboardType: TextInputType.number,
decoration: InputDecoration(
labelText: 'Штрих-код товару',
prefixIcon: const Icon(Icons.qr_code_2),
suffixIcon: IconButton(
icon: const Icon(Icons.camera_alt, color: Color(0xFF007BFF)),
onPressed: () async {
final scanned = await scanBarcodeWithCamera(context, title: 'Сканування товару');
if (scanned != null) _onProductScanned(scanned);
},
),
),
onSubmitted: _onProductScanned,
),
const SizedBox(height: 20),
FilledButton(onPressed: () => _onProductScanned(_barcodeCtrl.text), child: const Text('Підтвердити')),
]),
),
);
}
}
class QuantityScreen extends StatefulWidget {
final InventoryTask task;
final StorageCell cell;
final ProductItem product;
final ProductUnit scannedUnit;
const QuantityScreen({super.key, required this.task, required this.cell, required this.product, required this.scannedUnit});
@override
State createState() => _QuantityScreenState();
}
class _QuantityScreenState extends State {
late final Map<String, TextEditingController> _controllers;
double _totalBase = 0.0;
@override
void initState() {
super.initState();
_controllers = {for (var u in widget.product.units) u.name: TextEditingController()};
}
void _recalculateTotal() {
double sum = 0.0;
for (var u in widget.product.units) {
final raw = _controllers[u.name]!.text.replaceAll(',', '.');
sum += (double.tryParse(raw) ?? 0.0) * u.coefficientToBase;
}
setState(() => _totalBase = sum);
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(title: const Text('Введення кількості'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: Padding(
padding: const EdgeInsets.all(16),
child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
Text(widget.product.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
const SizedBox(height: 12),
Expanded(
child: ListView(
children: widget.product.units.map((u) => Padding(
padding: const EdgeInsets.only(bottom: 12),
child: TextField(
controller: controllers[u.name],
keyboardType: const TextInputType.numberWithOptions(decimal: true),
inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,]'))],
decoration: InputDecoration(labelText: '${u.name} (коеф: ${u.coefficientToBase})'),
onChanged: () => _recalculateTotal(),
),
)).toList(),
),
),
Text('Всього в базових одиницях: ${_totalBase.toStringAsFixed(2)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
const SizedBox(height: 12),
FilledButton(
onPressed: totalBase > 0 ? () {
Navigator.of(context).pushReplacement(MaterialPageRoute(
builder: () => ExtraParamsScreen(task: widget.task, cell: widget.cell, product: widget.product, scannedUnit: widget.scannedUnit, baseQuantity: _totalBase),
));
} : null,
child: const Text('Далі'),
),
]),
),
);
}
}
class ExtraParamsScreen extends StatefulWidget {
final InventoryTask task;
final StorageCell cell;
final ProductItem product;
final ProductUnit scannedUnit;
final double baseQuantity;
const ExtraParamsScreen({super.key, required this.task, required this.cell, required this.product, required this.scannedUnit, required this.baseQuantity});
@override
State createState() => _ExtraParamsScreenState();
}
class _ExtraParamsScreenState extends State {
final TextEditingController _bbdCtrl = TextEditingController();
final TextEditingController _seriesCtrl = TextEditingController();
final TextEditingController _batchCtrl = TextEditingController();
bool _isDefect = false;
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(title: const Text('Додаткові параметри'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: Padding(
padding: const EdgeInsets.all(16),
child: Column(children: [
TextField(
controller: _bbdCtrl,
readOnly: true,
onTap: () async {
final picked = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2035));
if (picked != null) setState(() => _bbdCtrl.text = DateFormat('dd.MM.yyyy').format(picked));
},
decoration: const InputDecoration(labelText: 'Кінцевий строк (BBD)', suffixIcon: Icon(Icons.calendar_today)),
),
const SizedBox(height: 12),
TextField(controller: _seriesCtrl, decoration: const InputDecoration(labelText: 'Серійний номер')),
const SizedBox(height: 12),
TextField(controller: _batchCtrl, decoration: const InputDecoration(labelText: 'Партія')),
SwitchListTile(title: const Text('Ознака браку'), value: _isDefect, onChanged: (v) => setState(() => _isDefect = v)),
const Spacer(),
SizedBox(
width: double.infinity,
child: FilledButton(
onPressed: () async {
await LocalDbService.instance.upsertScanResult(
taskId: widget.task.id, cellAddress: widget.cell.address, productCode: widget.product.code,
productName: widget.product.name, barcode: widget.scannedUnit.barcode, baseQuantity: widget.baseQuantity,
bbdDate: _bbdCtrl.text.isEmpty ? null : _bbdCtrl.text, series: _seriesCtrl.text.isEmpty ? null : _seriesCtrl.text,
batch: _batchCtrl.text.isEmpty ? null : _batchCtrl.text, isDefect: isDefect,
);
if (!mounted) return;
Navigator.of(context).pushReplacement(MaterialPageRoute(builder: () => ResultScreen(task: widget.task, cell: widget.cell)));
},
child: const Text('Зберегти'),
),
),
]),
),
);
}
}
class ResultScreen extends StatefulWidget {
final InventoryTask task;
final StorageCell cell;
const ResultScreen({super.key, required this.task, required this.cell});
@override
State createState() => _ResultScreenState();
}
class _ResultScreenState extends State {
List<Map<String, dynamic>> _rows = [];
@override
void initState() {
super.initState();
_loadRows();
}
Future _loadRows() async {
final data = await LocalDbService.instance.getResultsByCell(widget.task.id, widget.cell.address);
setState(() => _rows = data);
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(title: Text('Результат | ${widget.cell.address}'), backgroundColor: const Color(0xFF007BFF), foregroundColor: Colors.white),
body: Column(children: [
Expanded(
child: ListView.builder(
itemCount: _rows.length,
itemBuilder: (ctx, i) {
final r = rows[i];
return ListTile(
title: Text(r['product_name'], style: const TextStyle(fontWeight: FontWeight.bold)),
subtitle: Text('Кількість: ${r['base_quantity']} баз. од.'),
);
},
),
),
Padding(
padding: const EdgeInsets.all(12),
child: Row(children: [
Expanded(child: OutlinedButton(onPressed: () {
Navigator.of(context).pushReplacement(MaterialPageRoute(builder: () => ProductScanScreen(task: widget.task, cell: widget.cell)));
}, child: const Text('Додати товар'))),
const SizedBox(width: 12),
Expanded(child: FilledButton(onPressed: () async {
await LocalDbService.instance.markCellAsSynced(widget.task.id, widget.cell.address);
setState(() => widget.cell.status = TaskStatus.review);
if (!mounted) return;
await showStvAlert(context, 'Успіх', 'Результати відправлено. Статус: Перевірка.', autoCloseSeconds: 2);
if (mounted) Navigator.of(context).pop();
}, child: const Text('Завершити комірку'))),
]),
),
]),
);
}
}
