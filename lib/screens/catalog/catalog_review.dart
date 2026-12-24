/// One field returned by the supplier catalog planner. Keys are opaque.
class CatalogChange {
  CatalogChange(Map<String, dynamic> data)
    : key = data['key'] as String,
      field = data['field'] as String,
      before = data['before'] as String? ?? '',
      after = data['after'] as String? ?? '',
      reason = data['reason'] as String? ?? '',
      recommended = data['checked'] == true,
      disabled = data['disabled'] == true,
      requires = List<String>.from(data['requires'] ?? const []),
      labels = [
        for (final part in ['region', 'line', 'product'])
          if ((data[part] as String? ?? '').isNotEmpty) data[part] as String,
      ];

  final String key, field, before, after, reason;
  final bool recommended, disabled;
  final List<String> requires, labels;
}

/// Groups retain the full path so identical names under different parents
/// can be folded or toggled independently.
class CatalogGroup {
  CatalogGroup(this.label, this.depth);
  final String label;
  final int depth;
  final children = <String, CatalogGroup>{};
  final fields = <CatalogChange>[];
  final keys = <String>[];

  void add(CatalogChange row) {
    if (!row.disabled) keys.add(row.key);
    if (depth == row.labels.length) {
      fields.add(row);
      return;
    }
    final name = row.labels[depth];
    children.putIfAbsent(name, () => CatalogGroup(name, depth + 1)).add(row);
  }

  Iterable<Object> visible(Set<CatalogGroup> folded) sync* {
    yield* fields;
    for (final child in children.values) {
      yield child;
      if (!folded.contains(child)) yield* child.visible(folded);
    }
  }
}

class CatalogReview {
  CatalogReview.fromJson(Map<String, dynamic> data)
    : revision = data['revision'] as String? ?? '',
      undo = data['undo'] as String? ?? '' {
    if (revision.length != 64 || !data.containsKey('changes')) {
      throw const FormatException('主控未返回有效的差异清单，请检查主控版本。');
    }
    for (final entry in data['changes'] as List? ?? const []) {
      final row = CatalogChange(entry as Map<String, dynamic>);
      if (row.key.isEmpty || rows.containsKey(row.key)) {
        throw const FormatException('差异清单存在重复或缺失的标识，请重新计算。');
      }
      rows[row.key] = row;
      root.add(row);
      for (final dependency in row.requires) {
        dependents.putIfAbsent(dependency, () => []).add(row.key);
      }
    }
    if (rows.values.any(
      (row) =>
          !row.disabled &&
          row.requires.any((key) => rows[key]?.disabled != false),
    )) {
      throw const FormatException('差异清单缺少必要的上级变更，请重新计算。');
    }
    reset();
  }

  final String revision, undo;
  final rows = <String, CatalogChange>{};
  final root = CatalogGroup('', 0);
  final dependents = <String, List<String>>{};
  final selected = <String>{};

  void reset() {
    selected.clear();
    // Never auto-select a non-recommended parent, even on a malformed preview.
    for (final row in rows.values) {
      if (row.recommended && !row.disabled) selected.add(row.key);
    }
    toggle(rows.keys.where((key) => !selected.contains(key)), false);
  }

  void toggle(Iterable<String> keys, bool checked) {
    final visited = <String>{};
    void remove(String key) {
      if (!visited.add(key)) return;
      selected.remove(key);
      dependents[key]?.forEach(remove);
    }

    bool add(String key) {
      if (selected.contains(key)) return true;
      final row = rows[key];
      if (row == null || row.disabled || !visited.add(key)) return false;
      if (!row.requires.every(add)) return false;
      selected.add(key);
      return true;
    }

    for (final key in keys) {
      if (checked) {
        add(key);
      } else {
        remove(key);
      }
    }
  }
}
