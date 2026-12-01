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

/// A table on wide windows; a list of rows on a phone. Tapping a heading
/// sorts by it (again to reverse, a third time for the usual order); on a
/// phone a Sort menu does the same.
class LedgerTable extends StatefulWidget {
  const LedgerTable({
    super.key,
    required this.headers,
    required this.rows,
    required this.empty,
    this.titleColumn = 1,
    this.limit,
  });

  final List<String> headers;

  /// On a phone, the cell each row's title shows (the rest go under it).
  final int titleColumn;

  /// Show only this many rows (after sorting), with a Show all button.
  final int? limit;

  /// Cells (the last is the amount), what a tap does, a button for the
  /// row (e.g. Send bill), and what tapping the name (the second cell)
  /// does instead, e.g. open the client.
  final List<
    ({
      List<String> cells,
      VoidCallback onTap,
      Widget? action,
      VoidCallback? onName,
    })
  >
  rows;
  final String empty;

  @override
  State<LedgerTable> createState() => _LedgerTableState();
}

/// What a cell sorts by: the first column is a date (mm/dd/yy), the last
/// an amount ("—" for none); the rest sort as text.
Comparable<Object>? ledgerSortKey(String cell, int column, int columns) {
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
  if (column == columns - 1) {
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
}) {
  if (column == null) return rows;
  final indexed = rows.indexed.toList();
  indexed.sort((a, b) {
    final ca = cellsOf(a.$2);
    final cb = cellsOf(b.$2);
    final ka = ledgerSortKey(ca[column], column, ca.length);
    final kb = ledgerSortKey(cb[column], column, cb.length);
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
          final wide = constraints.maxWidth >= (buttons ? 820 : 640);
          if (!wide) {
            final list = Card.outlined(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      onTap: r.onTap,
                      title: Align(
                        alignment: Alignment.centerLeft,
                        child: NameCell(
                          r.cells[widget.titleColumn].isEmpty
                              ? '—'
                              : r.cells[widget.titleColumn],
                          onTap: widget.titleColumn == 1 ? r.onName : null,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [
                              for (final (i, c) in r.cells.indexed)
                                if (i != widget.titleColumn &&
                                    i != r.cells.length - 1)
                                  c,
                            ].where((c) => c.isNotEmpty).join(' · '),
                          ),
                          ?r.action,
                        ],
                      ),
                      trailing: Text(
                        r.cells.last,
                        style: theme.textTheme.titleMedium,
                      ),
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
                            mainAxisAlignment: i == headers.length - 1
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
                headers.length - 1: const FixedColumnWidth(120),
                if (actions) headers.length: const IntrinsicColumnWidth(),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: scheme.outlineVariant),
              ),
              children: [
                headerRow([...headers, if (actions) '']),
                for (final r in rows)
                  TableRow(
                    children: [
                      for (final (i, c) in r.cells.indexed)
                        TableRowInkWell(
                          onTap: r.onTap,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: i == 1 && r.onName != null
                                ? Align(
                                    alignment: Alignment.centerLeft,
                                    child: NameCell(c, onTap: r.onName),
                                  )
                                : Text(
                                    c,
                                    textAlign: i == r.cells.length - 1
                                        ? TextAlign.right
                                        : TextAlign.left,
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
