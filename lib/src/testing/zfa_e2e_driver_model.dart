part of 'zfa_e2e_driver.dart';

/// One rectangle in logical pixels, as the UI tree reports it.
final class ZfaE2eRect {
  const ZfaE2eRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  factory ZfaE2eRect.fromJson(Object? json) {
    if (json is Map<String, Object?>) {
      return ZfaE2eRect(
        left: _number(json['left']),
        top: _number(json['top']),
        width: _number(json['width']),
        height: _number(json['height']),
      );
    }
    if (json is List<Object?> && json.length >= 4) {
      return ZfaE2eRect(
        left: _number(json[0]),
        top: _number(json[1]),
        width: _number(json[2]),
        height: _number(json[3]),
      );
    }
    return const ZfaE2eRect(left: 0, top: 0, width: 0, height: 0);
  }

  /// The left edge.
  final double left;

  /// The top edge.
  final double top;

  /// The width.
  final double width;

  /// The height.
  final double height;

  /// The wire form.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'left': left,
      'top': top,
      'width': width,
      'height': height,
    };
  }

  @override
  String toString() {
    return 'ZfaE2eRect($left, $top, $width x $height)';
  }
}

/// One contract-addressed node of the live UI tree.
final class ZfaE2eNode {
  const ZfaE2eNode({
    required this.contractId,
    this.text,
    this.value,
    this.enabled = true,
    this.visible = true,
    this.bounds,
    this.children = const <ZfaE2eNode>[],
  });

  factory ZfaE2eNode.fromJson(Object? json, {String fallbackId = ''}) {
    if (json is! Map<String, Object?>) {
      return ZfaE2eNode(contractId: fallbackId);
    }
    final declared = json['contractId'];
    final rawChildren = json['children'];
    final children = <ZfaE2eNode>[];
    if (rawChildren is List<Object?>) {
      for (final child in rawChildren) {
        children.add(ZfaE2eNode.fromJson(child));
      }
    } else if (rawChildren is Map<String, Object?>) {
      for (final entry in rawChildren.entries) {
        children.add(ZfaE2eNode.fromJson(entry.value, fallbackId: entry.key));
      }
    }
    final rawBounds = json['bounds'];
    return ZfaE2eNode(
      contractId: declared is String && declared.isNotEmpty
          ? declared
          : fallbackId,
      text: _textOf(json),
      value: json['value'],
      enabled: json['enabled'] != false,
      visible: json['visible'] != false,
      bounds: rawBounds == null ? null : ZfaE2eRect.fromJson(rawBounds),
      children: children,
    );
  }

  /// The stable contract id the app addresses this node by.
  final String contractId;

  /// The resolved text, when the node renders one.
  final String? text;

  /// The resolved value, when the node carries one.
  final Object? value;

  /// Whether the node accepts interaction.
  final bool enabled;

  /// Whether the node is on screen.
  final bool visible;

  /// The node's bounds, when the backend reports them.
  final ZfaE2eRect? bounds;

  /// The child nodes, in tree order.
  final List<ZfaE2eNode> children;

  /// Every node of this subtree, depth first, this one included.
  Iterable<ZfaE2eNode> get flattened sync* {
    yield this;
    for (final child in children) {
      yield* child.flattened;
    }
  }

  /// The node carrying [contractId], or `null`.
  ZfaE2eNode? find(String contractId) {
    for (final node in flattened) {
      if (node.contractId == contractId) return node;
    }
    return null;
  }

  /// The wire form.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'contractId': contractId,
      if (text != null) 'text': text,
      if (value != null) 'value': value,
      'enabled': enabled,
      'visible': visible,
      if (bounds != null) 'bounds': bounds!.toJson(),
      if (children.isNotEmpty)
        'children': <Object?>[for (final child in children) child.toJson()],
    };
  }

  @override
  String toString() {
    return 'ZfaE2eNode($contractId, text: $text)';
  }
}

/// The structural difference between two UI trees, by contract id.
final class ZfaE2eTreeDiff {
  const ZfaE2eTreeDiff({
    required this.added,
    required this.removed,
    required this.changed,
  });

  factory ZfaE2eTreeDiff.between(ZfaE2eNode before, ZfaE2eNode after) {
    final beforeById = <String, ZfaE2eNode>{
      for (final node in before.flattened) node.contractId: node,
    };
    final afterById = <String, ZfaE2eNode>{
      for (final node in after.flattened) node.contractId: node,
    };
    final added = <String>[
      for (final id in afterById.keys)
        if (!beforeById.containsKey(id)) id,
    ]..sort();
    final removed = <String>[
      for (final id in beforeById.keys)
        if (!afterById.containsKey(id)) id,
    ]..sort();
    final changed = <String>[];
    for (final entry in afterById.entries) {
      final previous = beforeById[entry.key];
      if (previous == null) continue;
      if (!_sameZfaE2eNode(previous, entry.value)) {
        changed.add(entry.key);
      }
    }
    changed.sort();
    return ZfaE2eTreeDiff(added: added, removed: removed, changed: changed);
  }

  /// The contract ids present only in the newer tree.
  final List<String> added;

  /// The contract ids present only in the older tree.
  final List<String> removed;

  /// The contract ids present in both whose resolved state moved.
  final List<String> changed;

  /// Whether the two trees are structurally equal.
  bool isEmpty() {
    return added.isEmpty && removed.isEmpty && changed.isEmpty;
  }

  /// The wire form.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'added': added,
      'removed': removed,
      'changed': changed,
    };
  }

  @override
  String toString() {
    return 'ZfaE2eTreeDiff(added: $added, removed: $removed, '
        'changed: $changed)';
  }
}
