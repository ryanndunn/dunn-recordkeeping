import 'package:material_ui/material_ui.dart';

/// "$1,234.50".
String money(double v) {
  final cents = (v * 100).round();
  final neg = cents < 0;
  final whole = (cents.abs() ~/ 100).toString();
  final buf = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buf.write(',');
    buf.write(whole[i]);
  }
  final c = (cents.abs() % 100).toString().padLeft(2, '0');
  return '${neg ? '-' : ''}\$$buf.$c';
}

/// The light shade on every other row of a table or list ([i] from 0).
Color? stripeColor(ColorScheme scheme, int i) =>
    i.isOdd ? scheme.onSurface.withValues(alpha: 0.045) : null;

/// [child] (a list row) shaded if it's an odd row, keeping its tap ripple.
Widget striped(BuildContext context, int i, Widget child) {
  final color = stripeColor(Theme.of(context).colorScheme, i);
  return color == null ? child : Material(color: color, child: child);
}

/// A table on wide windows; a list of rows on a phone. Tapping a heading
/// sorts by it (again to reverse, a third time for the usual order); on a
/// phone a Sort menu does the same. Every other row is lightly shaded, and
/// rows that need attention ([warn]) are tinted red.
/// One row of a [LedgerTable] (see [LedgerTable.rows]).
typedef LedgerRow = ({
  List<String> cells,
  VoidCallback onTap,
  Widget? action,
  VoidCallback? onName,
  bool warn,
  Map<int, Widget>? widgets,
});

class LedgerTable extends StatefulWidget {
  const LedgerTable({
    super.key,
    required this.headers,
    required this.rows,
    required this.empty,
    this.titleColumn = 1,
    this.nameColumn = 1,
    this.amountColumn = true,
    this.limit,
  });

  final List<String> headers;

  /// On a phone, the cell each row's title shows (the rest go under it).
  final int titleColumn;

  /// The cell that rows' [onName] opens (e.g. the client's name).
  final int nameColumn;

  /// The last column is an amount: right-aligned, sorted as a number, and
  /// on a phone shown at the end of each row.
  final bool amountColumn;

  /// Show only this many rows (after sorting), with a Show all button.
  final int? limit;

  /// Cells (the last is the amount), what a tap does, a button for the
  /// row (e.g. Send bill), what tapping the name ([nameColumn]) does
  /// instead, e.g. open the client, whether it needs attention, and
  /// widgets shown in place of some cells (by column; the cell's text
  /// still sorts it).
  final List<LedgerRow> rows;
  final String empty;

  @override
  State<LedgerTable> createState() => _LedgerTableState();
}

/// What a cell sorts by: the first column is a date (mm/dd/yy), the last
/// an amount ("—" for none) unless not [amount]; the rest sort as text.
Comparable<Object>? ledgerSortKey(
  String cell,
  int column,
  int columns, {
  bool amount = true,
}) {
  if (column == 0) {
    final m = RegExp(r'^(\d{2})/(\d{2})/(\d{2})$').firstMatch(cell);
    if (m != null) {
      return DateTime(
        2000 + int.parse(m[3]!),
        int.parse(m[1]!),
        int.parse(m[2]!),
      );
    }
  }
  if (column == 0) return null;
  if (amount && column == columns - 1) {
    return double.tryParse(cell.replaceAll(RegExp(r'[^0-9.\-]'), ''));
  }
  return cell.isEmpty ? null : cell.toLowerCase();
}

/// [rows] sorted by [column] ([ascending] or not), blanks last; the order
/// they came in when [column] is null. Ties keep that order too.
List<T> sortLedgerRows<T>(
  List<T> rows,
  List<String> Function(T row) cellsOf,
  int? column, {
  required bool ascending,
  bool amountLast = true,
}) {
  if (column == null) return rows;
  final indexed = rows.indexed.toList();
  indexed.sort((a, b) {
    final ca = cellsOf(a.$2);
    final cb = cellsOf(b.$2);
    final ka = ledgerSortKey(ca[column], column, ca.length, amount: amountLast);
    final kb = ledgerSortKey(cb[column], column, cb.length, amount: amountLast);
    if (ka == null || kb == null) {
      if (ka == null && kb == null) return a.$1.compareTo(b.$1);
      return ka == null ? 1 : -1;
    }
    final c = ascending ? ka.compareTo(kb) : kb.compareTo(ka);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final (_, r) in indexed) r];
}

class _LedgerTableState extends State<LedgerTable> {
  /// On a phone, one row as a small card: its title (and amount) on top,
  /// then every other column under its heading, two or three across.
  Widget _phoneRow(
    LedgerRow r, {
    required Color? color,
    required double width,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = widget.titleColumn;
    final last = r.cells.length - 1;
    final fields = [
      for (var i = 0; i < r.cells.length; i++)
        if (i != title && !(widget.amountColumn && i == last)) i,
    ];
    const gap = 12.0;
    final inner = width - 24;
    final across = inner >= 480 ? 3 : 2;
    final fieldWidth = ((inner - gap * (across - 1)) / across).floorToDouble();
    final heading = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    Widget value(int i) {
      final w = r.widgets?[i];
      if (w != null) return w;
      if (i == widget.nameColumn && r.onName != null) {
        return NameCell(r.cells[i], onTap: r.onName);
      }
      return Text(r.cells[i].isEmpty ? '—' : r.cells[i]);
    }

    return Material(
      color: color ?? Colors.transparent,
      child: InkWell(
        onTap: r.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: theme.textTheme.titleMedium,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child:
                            r.widgets?[title] ??
                            NameCell(
                              r.cells[title].isEmpty ? '—' : r.cells[title],
                              onTap: title == widget.nameColumn
                                  ? r.onName
                                  : null,
                            ),
                      ),
                    ),
                  ),
                  if (widget.amountColumn)
                    Text(r.cells[last], style: theme.textTheme.titleMedium),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: gap,
                runSpacing: 8,
                children: [
                  for (final i in fields)
                    SizedBox(
                      width: fieldWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.headers[i], style: heading),
                          const SizedBox(height: 2),
                          value(i),
                        ],
                      ),
                    ),
                ],
              ),
              if (r.action != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: r.action,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  int? _column;
  bool _ascending = true;
  bool _all = false;

  /// Ascending, then descending, then back to the usual order.
  void _sortBy(int column) => setState(() {
    if (_column != column) {
      _column = column;
      _ascending = true;
    } else if (_ascending) {
      _ascending = false;
    } else {
      _column = null;
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final headers = widget.headers;
    final empty = widget.empty;
    final sorted = sortLedgerRows(
      widget.rows,
      (r) => r.cells,
      _column,
      ascending: _ascending,
      amountLast: widget.amountColumn,
    );
    final limit = widget.limit;
    final cut = !_all && limit != null && sorted.length > limit;
    final rows = cut ? sorted.take(limit).toList() : sorted;
    // Show all / Show fewer, under the table.
    Widget withMore(Widget table) => limit == null || sorted.length <= limit
        ? table
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              table,
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _all = !_all),
                  child: Text(
                    _all ? 'Show fewer' : 'Show all ${sorted.length}',
                  ),
                ),
              ),
            ],
          );
    final arrow = _ascending ? Icons.arrow_upward : Icons.arrow_downward;
    // Every other row shaded; rows needing attention tinted red.
    Color? shade(int i, bool warn) => warn
        ? scheme.errorContainer.withValues(alpha: 0.6)
        : stripeColor(scheme, i);
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(empty),
      );
    }
    return withMore(
      LayoutBuilder(
        builder: (context, constraints) {
          // Row buttons need room beside the columns, or the text columns
          // get squeezed to nothing.
          final buttons = rows.any((r) => r.action != null);
          final wide =
              constraints.maxWidth >= (buttons ? 820 : 640) &&
              constraints.maxWidth >= headers.length * 115;
          if (!wide) {
            final list = Card.outlined(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0) const Divider(height: 1),
                    _phoneRow(
                      r,
                      color: shade(i, r.warn),
                      width: constraints.maxWidth,
                    ),
                  ],
                ],
              ),
            );
            if (rows.length < 2) return list;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: PopupMenuButton<int>(
                    tooltip: 'Sort',
                    onSelected: _sortBy,
                    itemBuilder: (_) => [
                      for (final (i, h) in headers.indexed)
                        PopupMenuItem(
                          value: i,
                          child: Row(
                            children: [
                              Expanded(child: Text(h)),
                              if (_column == i) Icon(arrow, size: 18),
                            ],
                          ),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.sort, size: 18),
                          const SizedBox(width: 4),
                          Text(
                            _column == null
                                ? 'Sort'
                                : 'Sort: ${headers[_column!]}',
                            style: theme.textTheme.labelLarge,
                          ),
                          if (_column != null) Icon(arrow, size: 16),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                list,
              ],
            );
          }
          // The headings: tap one to sort by it.
          TableRow headerRow(List<String> cells) => TableRow(
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh),
            children: [
              for (final (i, c) in cells.indexed)
                c.isEmpty
                    ? const SizedBox.shrink()
                    : InkWell(
                        onTap: () => _sortBy(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            // The amount column, even with a button column
                            // after it.
                            mainAxisAlignment:
                                widget.amountColumn && i == headers.length - 1
                                ? MainAxisAlignment.end
                                : MainAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Text(
                                  c,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: _column == i ? scheme.primary : null,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              // The arrow when sorted by it; otherwise a
                              // faint up-down icon, to show it can be.
                              _column == i
                                  ? Icon(arrow, size: 16, color: scheme.primary)
                                  : Icon(
                                      Icons.unfold_more,
                                      size: 16,
                                      color: scheme.onSurfaceVariant.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                            ],
                          ),
                        ),
                      ),
            ],
          );
          final actions = rows.any((r) => r.action != null);
          return Card.outlined(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: {
                0: const FixedColumnWidth(100),
                if (widget.amountColumn)
                  headers.length - 1: const FixedColumnWidth(120),
                if (actions) headers.length: const IntrinsicColumnWidth(),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: scheme.outlineVariant),
              ),
              children: [
                headerRow([...headers, if (actions) '']),
                for (final (n, r) in rows.indexed)
                  TableRow(
                    decoration: BoxDecoration(color: shade(n, r.warn)),
                    children: [
                      for (final (i, c) in r.cells.indexed)
                        TableRowInkWell(
                          onTap: r.onTap,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: r.widgets?[i] != null
                                ? Align(
                                    alignment: Alignment.centerLeft,
                                    child: r.widgets![i],
                                  )
                                : i == widget.nameColumn && r.onName != null
                                ? Align(
                                    alignment: Alignment.centerLeft,
                                    child: NameCell(c, onTap: r.onName),
                                  )
                                : Text(
                                    c,
                                    textAlign:
                                        widget.amountColumn &&
                                            i == r.cells.length - 1
                                        ? TextAlign.right
                                        : TextAlign.left,
                                    style: r.warn
                                        ? TextStyle(
                                            color: scheme.onErrorContainer,
                                          )
                                        : null,
                                  ),
                          ),
                        ),
                      if (actions)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: r.action ?? const SizedBox.shrink(),
                        ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A name that opens something (e.g. the client's page) when tapped.
class NameCell extends StatelessWidget {
  const NameCell(this.name, {super.key, this.onTap});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return Text(name);
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Text(
        name,
        style: TextStyle(
          color: scheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: scheme.primary.withValues(alpha: 0.5),
        ),
      ),
    );
  }
}
