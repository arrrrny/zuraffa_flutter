// dart format width=80
part of 'zfa_e2e_driver.dart';

// ignore_for_file: type=lint
final class _ZorphyCopyWithSentinel {
  const _ZorphyCopyWithSentinel();
}

const Object _sentinel = _ZorphyCopyWithSentinel();
bool _zorphyCopyWithIdentical(Object? a, Object? b) {
  return identical(a, b);
}

final class ZfaE2eRect implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  /// Mirrors the spec constructor, so a caller can build this value
  /// where a constant is required — an annotation, a `const` default.
  ///
  /// The parameters are FIELD FORMALS: no collection field is copied, so
  /// a mutable collection handed here becomes this value's contents.
  /// Pass an immutable collection, or use [fromTrusted], which snapshots
  /// every collection it is handed.
  const ZfaE2eRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  const ZfaE2eRect.fromTrusted({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;

  final double top;

  final double width;

  final double height;

  static const ZfaE2eRectLenses lenses = ZfaE2eRectLenses();

  static const ZorphyValueDescriptor<ZfaE2eRect> descriptor =
      _ZfaE2eRectDescriptor._();

  static const String leftPointer = '/left';

  static const String topPointer = '/top';

  static const String widthPointer = '/width';

  static const String heightPointer = '/height';

  ZfaE2eRectCopyWith get copyWith => _ZfaE2eRectCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ZfaE2eRect &&
        this.left == other.left &&
        this.top == other.top &&
        this.width == other.width &&
        this.height == other.height;
  }

  @override
  int get hashCode => Object.hashAll([left, top, width, height]);

  @override
  String toString() =>
      'ZfaE2eRect(left: ${left}, top: ${top}, width: ${width}, height: ${height})';

  static ZorphyBoundaryResult<ZfaE2eRect> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
    int depth = 0,
    int maxDepth = 64,
  }) {
    final violations = <FieldViolation>[];
    var rawMap = raw;
    final persistedVersion = rawMap['schemaVersion'] ?? 1;
    if (persistedVersion is! int) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion > 1) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int <= 1',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion < 1) {
      rawMap = rawMap;
    }
    if (rawMap.containsKey('schemaVersion')) {
      rawMap = Map<String, Object?>.of(rawMap)..remove('schemaVersion');
    }
    if (depth > maxDepth) {
      return BoundaryErr<ZfaE2eRect>(
        targetType: 'ZfaE2eRect',
        violations: <FieldViolation>[
          FieldViolation(
            path: '',
            expected: 'depth <= $maxDepth',
            actual: 'depth $depth',
            code: 'max_depth_exceeded',
          ),
        ],
      );
    }
    if (mode == ZorphyWireMode.strict) {
      for (final key in rawMap.keys) {
        if (!<String>{'left', 'top', 'width', 'height'}.contains(key)) {
          violations.add(
            FieldViolation(
              path: '/${ZorphyPatchWire.pointerToken(key)}',
              expected: 'a declared field',
              actual: 'unknown key',
              code: 'unknown_field',
            ),
          );
        }
      }
    }
    final Object? raw_left = rawMap['left'];
    final double? _left = _boundaryDouble(raw_left, leftPointer, violations);
    final Object? raw_top = rawMap['top'];
    final double? _top = _boundaryDouble(raw_top, topPointer, violations);
    final Object? raw_width = rawMap['width'];
    final double? _width = _boundaryDouble(raw_width, widthPointer, violations);
    final Object? raw_height = rawMap['height'];
    final double? _height = _boundaryDouble(
      raw_height,
      heightPointer,
      violations,
    );
    if (violations.isNotEmpty) {
      return BoundaryErr<ZfaE2eRect>(
        targetType: 'ZfaE2eRect',
        violations: violations,
      );
    }
    return BoundaryOk<ZfaE2eRect>(
      ZfaE2eRect.fromTrusted(
        left: _left!,
        top: _top!,
        width: _width!,
        height: _height!,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding ZfaE2eRect',
      );
    }
    final map = <String, Object?>{};
    map['left'] = this.left;
    map['top'] = this.top;
    map['width'] = this.width;
    map['height'] = this.height;
    return map;
  }

  static ZorphyBoundaryResult<ZfaE2eRect> fromJson(Map<String, dynamic> json) {
    return ZfaE2eRect.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [ZfaE2eRect].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<ZfaE2eRect, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      leftPointer => ZorphyLens<ZfaE2eRect, Object?>(
        path: leftPointer,
        get: (root) => root.left,
        set: (root, value) => root.copyWith(left: value as double),
      ),
      topPointer => ZorphyLens<ZfaE2eRect, Object?>(
        path: topPointer,
        get: (root) => root.top,
        set: (root, value) => root.copyWith(top: value as double),
      ),
      widthPointer => ZorphyLens<ZfaE2eRect, Object?>(
        path: widthPointer,
        get: (root) => root.width,
        set: (root, value) => root.copyWith(width: value as double),
      ),
      heightPointer => ZorphyLens<ZfaE2eRect, Object?>(
        path: heightPointer,
        get: (root) => root.height,
        set: (root, value) => root.copyWith(height: value as double),
      ),
      _ => null,
    };
  }
}

abstract interface class ZfaE2eRectCopyWith {
  ZfaE2eRect call({double? left, double? top, double? width, double? height});
}

final class _ZfaE2eRectCopyWith implements ZfaE2eRectCopyWith {
  const _ZfaE2eRectCopyWith(this._value);

  final ZfaE2eRect _value;

  @override
  ZfaE2eRect call({Object? left, Object? top, Object? width, Object? height}) {
    _value;
    return ZfaE2eRect.fromTrusted(
      left: left == null ? _value.left : left as double,
      top: top == null ? _value.top : top as double,
      width: width == null ? _value.width : width as double,
      height: height == null ? _value.height : height as double,
    );
  }
}

class ZfaE2eRectMockData {
  ZfaE2eRectMockData._();

  static ZfaE2eRect single({int seed = 0, int depth = 0}) {
    return ZfaE2eRect.fromTrusted(
      left: (seed % 97 + 767).toDouble() + 0.5,
      top: (seed % 97 + 29).toDouble() + 0.5,
      width: (seed % 97 + 854).toDouble() + 0.5,
      height: (seed % 97 + 703).toDouble() + 0.5,
    );
  }

  static ZfaE2eRect? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<ZfaE2eRect> list({int count = 10}) {
    return List<ZfaE2eRect>.generate(count, (index) => single(seed: index));
  }
}

final class ZfaE2eNode implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  /// Mirrors the spec constructor, so a caller can build this value
  /// where a constant is required — an annotation, a `const` default.
  ///
  /// The parameters are FIELD FORMALS: no collection field is copied, so
  /// a mutable collection handed here becomes this value's contents.
  /// Pass an immutable collection, or use [fromTrusted], which snapshots
  /// every collection it is handed.
  const ZfaE2eNode({
    required this.contractId,
    this.text,
    this.value,
    this.enabled = true,
    this.visible = true,
    this.bounds,
    this.children = const <ZfaE2eNode>[],
  });

  ZfaE2eNode.fromTrusted({
    required this.contractId,
    this.text,
    this.value,
    this.enabled = true,
    this.visible = true,
    this.bounds,
    List<ZfaE2eNode> children = const <ZfaE2eNode>[],
  }) : children = List<ZfaE2eNode>.unmodifiable(children);

  final String contractId;

  final String? text;

  final Object? value;

  final bool enabled;

  final bool visible;

  final ZfaE2eRect? bounds;

  final List<ZfaE2eNode> children;

  static const ZfaE2eNodeLenses lenses = ZfaE2eNodeLenses();

  static const ZorphyValueDescriptor<ZfaE2eNode> descriptor =
      _ZfaE2eNodeDescriptor._();

  static const String contractIdPointer = '/contractId';

  static const String textPointer = '/text';

  static const String valuePointer = '/value';

  static const String enabledPointer = '/enabled';

  static const String visiblePointer = '/visible';

  static const String boundsPointer = '/bounds';

  static const String childrenPointer = '/children';

  ZfaE2eNodeCopyWith get copyWith => _ZfaE2eNodeCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ZfaE2eNode &&
        this.contractId == other.contractId &&
        this.text == other.text &&
        this.value == other.value &&
        this.enabled == other.enabled &&
        this.visible == other.visible &&
        this.bounds == other.bounds &&
        ZorphyCollections.equals(this.children, other.children);
  }

  @override
  int get hashCode => Object.hashAll([
    contractId,
    text,
    value,
    enabled,
    visible,
    bounds,
    ZorphyCollections.hash(children),
  ]);

  @override
  String toString() =>
      'ZfaE2eNode(contractId: ${contractId}, text: ${text}, value: ${value}, enabled: ${enabled}, visible: ${visible}, bounds: ${bounds}, children: ${children})';

  static ZorphyBoundaryResult<ZfaE2eNode> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
    int depth = 0,
    int maxDepth = 64,
  }) {
    final violations = <FieldViolation>[];
    var rawMap = raw;
    final persistedVersion = rawMap['schemaVersion'] ?? 1;
    if (persistedVersion is! int) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion > 1) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int <= 1',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion < 1) {
      rawMap = rawMap;
    }
    if (rawMap.containsKey('schemaVersion')) {
      rawMap = Map<String, Object?>.of(rawMap)..remove('schemaVersion');
    }
    if (depth > maxDepth) {
      return BoundaryErr<ZfaE2eNode>(
        targetType: 'ZfaE2eNode',
        violations: <FieldViolation>[
          FieldViolation(
            path: '',
            expected: 'depth <= $maxDepth',
            actual: 'depth $depth',
            code: 'max_depth_exceeded',
          ),
        ],
      );
    }
    if (mode == ZorphyWireMode.strict) {
      for (final key in rawMap.keys) {
        if (!<String>{
          'contractId',
          'text',
          'value',
          'enabled',
          'visible',
          'bounds',
          'children',
        }.contains(key)) {
          violations.add(
            FieldViolation(
              path: '/${ZorphyPatchWire.pointerToken(key)}',
              expected: 'a declared field',
              actual: 'unknown key',
              code: 'unknown_field',
            ),
          );
        }
      }
    }
    final Object? raw_contractId = rawMap['contractId'];
    final String? _contractId = _boundaryAs<String>(
      raw_contractId,
      contractIdPointer,
      violations,
    );
    final Object? raw_text = rawMap['text'];
    String? _text;
    if (raw_text != null) {
      _text = _boundaryAs<String>(raw_text, textPointer, violations);
    }
    final Object? raw_value = rawMap['value'];
    Object? _value;
    if (raw_value != null) {
      _value = _boundaryAs<Object>(raw_value, valuePointer, violations);
    }
    final Object? raw_enabled = rawMap['enabled'];
    bool? _enabled;
    if (rawMap.containsKey('enabled')) {
      _enabled = _boundaryAs<bool>(raw_enabled, enabledPointer, violations);
    }
    final Object? raw_visible = rawMap['visible'];
    bool? _visible;
    if (rawMap.containsKey('visible')) {
      _visible = _boundaryAs<bool>(raw_visible, visiblePointer, violations);
    }
    final Object? raw_bounds = rawMap['bounds'];
    ZfaE2eRect? _bounds;
    if (raw_bounds != null) {
      final map_bounds = _boundaryObject(raw_bounds, boundsPointer, violations);
      if (map_bounds != null) {
        ZfaE2eRect.fromWire(
          map_bounds,
          mode: mode,
          depth: depth + 1,
          maxDepth: maxDepth,
        ).fold(
          (value) {
            _bounds = value;
          },
          (error) => violations.addAll(
            _boundaryPrefix(error.violations, boundsPointer),
          ),
        );
      }
    }
    final Object? raw_children = rawMap['children'];
    List<ZfaE2eNode>? _children;
    if (rawMap.containsKey('children')) {
      final list_children = _boundaryList(
        raw_children,
        childrenPointer,
        violations,
      );
      if (list_children != null) {
        final decoded_children = <ZfaE2eNode>[];
        for (var i = 0; i < list_children.length; i++) {
          final path_children = childrenPointer + '[$i]';
          final element_children = _boundaryObject(
            list_children[i],
            path_children,
            violations,
          );
          if (element_children != null) {
            ZfaE2eNode.fromWire(
              element_children,
              mode: mode,
              depth: depth + 1,
              maxDepth: maxDepth,
            ).fold(
              (value) => decoded_children.add(value),
              (error) => violations.addAll(
                _boundaryPrefix(error.violations, path_children),
              ),
            );
          }
        }
        _children = decoded_children;
      }
    }
    if (violations.isNotEmpty) {
      return BoundaryErr<ZfaE2eNode>(
        targetType: 'ZfaE2eNode',
        violations: violations,
      );
    }
    return BoundaryOk<ZfaE2eNode>(
      ZfaE2eNode.fromTrusted(
        contractId: _contractId!,
        text: _text,
        value: _value,
        enabled: rawMap.containsKey('enabled')
            ? _enabled!
            : _zorphyDefault_enabled(),
        visible: rawMap.containsKey('visible')
            ? _visible!
            : _zorphyDefault_visible(),
        bounds: _bounds,
        children: rawMap.containsKey('children')
            ? _children!
            : _zorphyDefault_children(),
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding ZfaE2eNode',
      );
    }
    final map = <String, Object?>{};
    map['contractId'] = this.contractId;
    final _text = this.text;
    if (_text != null) {
      map['text'] = _text;
    }
    final _value = this.value;
    if (_value != null) {
      map['value'] = _value;
    }
    map['enabled'] = this.enabled;
    map['visible'] = this.visible;
    final _bounds = this.bounds;
    if (_bounds != null) {
      map['bounds'] = _bounds.toWire(depth: depth + 1, maxDepth: maxDepth);
    }
    map['children'] = this.children
        .map((e) => e.toWire(depth: depth + 1, maxDepth: maxDepth))
        .toList();
    return map;
  }

  static bool _zorphyDefault_enabled() {
    return true;
  }

  static bool _zorphyDefault_visible() {
    return true;
  }

  static List<ZfaE2eNode> _zorphyDefault_children() {
    return const <ZfaE2eNode>[];
  }

  static ZorphyBoundaryResult<ZfaE2eNode> fromJson(Map<String, dynamic> json) {
    return ZfaE2eNode.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [ZfaE2eNode].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<ZfaE2eNode, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      contractIdPointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: contractIdPointer,
        get: (root) => root.contractId,
        set: (root, value) => root.copyWith(contractId: value as String),
      ),
      textPointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: textPointer,
        get: (root) => root.text,
        set: (root, value) => root.copyWith(text: value as String?),
      ),
      valuePointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: valuePointer,
        get: (root) => root.value,
        set: (root, value) => root.copyWith(value: value),
      ),
      enabledPointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: enabledPointer,
        get: (root) => root.enabled,
        set: (root, value) => root.copyWith(enabled: value as bool),
      ),
      visiblePointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: visiblePointer,
        get: (root) => root.visible,
        set: (root, value) => root.copyWith(visible: value as bool),
      ),
      boundsPointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: boundsPointer,
        get: (root) => root.bounds,
        set: (root, value) => root.copyWith(bounds: value as ZfaE2eRect?),
      ),
      childrenPointer => ZorphyLens<ZfaE2eNode, Object?>(
        path: childrenPointer,
        get: (root) => root.children,
        set: (root, value) =>
            root.copyWith(children: value as List<ZfaE2eNode>),
      ),
      _ => null,
    };
  }
}

abstract interface class ZfaE2eNodeCopyWith {
  ZfaE2eNode call({
    String? contractId,
    Object? text = _sentinel,
    Object? value = _sentinel,
    bool? enabled,
    bool? visible,
    Object? bounds = _sentinel,
    List<ZfaE2eNode>? children,
  });
}

final class _ZfaE2eNodeCopyWith implements ZfaE2eNodeCopyWith {
  const _ZfaE2eNodeCopyWith(this._value);

  final ZfaE2eNode _value;

  @override
  ZfaE2eNode call({
    Object? contractId,
    Object? text = _sentinel,
    Object? value = _sentinel,
    Object? enabled,
    Object? visible,
    Object? bounds = _sentinel,
    Object? children,
  }) {
    _value;
    return ZfaE2eNode.fromTrusted(
      contractId: contractId == null ? _value.contractId : contractId as String,
      text: _zorphyCopyWithIdentical(text, _sentinel)
          ? _value.text
          : text as String?,
      value: _zorphyCopyWithIdentical(value, _sentinel) ? _value.value : value,
      enabled: enabled == null ? _value.enabled : enabled as bool,
      visible: visible == null ? _value.visible : visible as bool,
      bounds: _zorphyCopyWithIdentical(bounds, _sentinel)
          ? _value.bounds
          : bounds as ZfaE2eRect?,
      children: children == null
          ? _value.children
          : children as List<ZfaE2eNode>,
    );
  }
}

class ZfaE2eNodeMockData {
  ZfaE2eNodeMockData._();

  static ZfaE2eNode single({int seed = 0, int depth = 0}) {
    if (depth > 8) {
      throw UnsupportedError(
        'ZfaE2eNodeMockData cannot seed a cyclic contract graph: the nested chain is deeper than 8 levels',
      );
    }
    return ZfaE2eNode.fromTrusted(
      contractId: 'contractid-${seed}',
      text: 'text-${seed}',
      enabled: (seed + 465) % 2 == 0,
      visible: seed.isEven,
      bounds: ZfaE2eRectMockData.maybeSingle(seed: seed, depth: depth + 1),
      children: [?ZfaE2eNodeMockData.maybeSingle(seed: seed, depth: depth + 1)],
    );
  }

  static ZfaE2eNode? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<ZfaE2eNode> list({int count = 10}) {
    return List<ZfaE2eNode>.generate(count, (index) => single(seed: index));
  }
}

final class ZfaE2eTreeDiff
    implements ZorphyValueBase, ZorphyBoundedWireEncodable {
  /// Mirrors the spec constructor, so a caller can build this value
  /// where a constant is required — an annotation, a `const` default.
  ///
  /// The parameters are FIELD FORMALS: no collection field is copied, so
  /// a mutable collection handed here becomes this value's contents.
  /// Pass an immutable collection, or use [fromTrusted], which snapshots
  /// every collection it is handed.
  const ZfaE2eTreeDiff({
    required this.added,
    required this.removed,
    required this.changed,
  });

  ZfaE2eTreeDiff.fromTrusted({
    required List<String> added,
    required List<String> removed,
    required List<String> changed,
  }) : added = List<String>.unmodifiable(added),
       removed = List<String>.unmodifiable(removed),
       changed = List<String>.unmodifiable(changed);

  final List<String> added;

  final List<String> removed;

  final List<String> changed;

  static const ZfaE2eTreeDiffLenses lenses = ZfaE2eTreeDiffLenses();

  static const ZorphyValueDescriptor<ZfaE2eTreeDiff> descriptor =
      _ZfaE2eTreeDiffDescriptor._();

  static const String addedPointer = '/added';

  static const String removedPointer = '/removed';

  static const String changedPointer = '/changed';

  ZfaE2eTreeDiffCopyWith get copyWith => _ZfaE2eTreeDiffCopyWith(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ZfaE2eTreeDiff &&
        ZorphyCollections.equals(this.added, other.added) &&
        ZorphyCollections.equals(this.removed, other.removed) &&
        ZorphyCollections.equals(this.changed, other.changed);
  }

  @override
  int get hashCode => Object.hashAll([
    ZorphyCollections.hash(added),
    ZorphyCollections.hash(removed),
    ZorphyCollections.hash(changed),
  ]);

  @override
  String toString() =>
      'ZfaE2eTreeDiff(added: ${added}, removed: ${removed}, changed: ${changed})';

  static ZorphyBoundaryResult<ZfaE2eTreeDiff> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
    int depth = 0,
    int maxDepth = 64,
  }) {
    final violations = <FieldViolation>[];
    var rawMap = raw;
    final persistedVersion = rawMap['schemaVersion'] ?? 1;
    if (persistedVersion is! int) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion > 1) {
      violations.add(
        FieldViolation(
          path: '/schemaVersion',
          expected: 'int <= 1',
          actual: _boundaryDescribe(persistedVersion),
        ),
      );
    } else if (persistedVersion < 1) {
      rawMap = rawMap;
    }
    if (rawMap.containsKey('schemaVersion')) {
      rawMap = Map<String, Object?>.of(rawMap)..remove('schemaVersion');
    }
    if (depth > maxDepth) {
      return BoundaryErr<ZfaE2eTreeDiff>(
        targetType: 'ZfaE2eTreeDiff',
        violations: <FieldViolation>[
          FieldViolation(
            path: '',
            expected: 'depth <= $maxDepth',
            actual: 'depth $depth',
            code: 'max_depth_exceeded',
          ),
        ],
      );
    }
    if (mode == ZorphyWireMode.strict) {
      for (final key in rawMap.keys) {
        if (!<String>{'added', 'removed', 'changed'}.contains(key)) {
          violations.add(
            FieldViolation(
              path: '/${ZorphyPatchWire.pointerToken(key)}',
              expected: 'a declared field',
              actual: 'unknown key',
              code: 'unknown_field',
            ),
          );
        }
      }
    }
    final Object? raw_added = rawMap['added'];
    List<String>? _added;
    final list_added = _boundaryList(raw_added, addedPointer, violations);
    if (list_added != null) {
      final decoded_added = <String>[];
      for (var i = 0; i < list_added.length; i++) {
        final path_added = addedPointer + '[$i]';
        final element_added = _boundaryAs<String>(
          list_added[i],
          path_added,
          violations,
        );
        if (element_added != null) {
          decoded_added.add(element_added);
        }
      }
      _added = decoded_added;
    }
    final Object? raw_removed = rawMap['removed'];
    List<String>? _removed;
    final list_removed = _boundaryList(raw_removed, removedPointer, violations);
    if (list_removed != null) {
      final decoded_removed = <String>[];
      for (var i = 0; i < list_removed.length; i++) {
        final path_removed = removedPointer + '[$i]';
        final element_removed = _boundaryAs<String>(
          list_removed[i],
          path_removed,
          violations,
        );
        if (element_removed != null) {
          decoded_removed.add(element_removed);
        }
      }
      _removed = decoded_removed;
    }
    final Object? raw_changed = rawMap['changed'];
    List<String>? _changed;
    final list_changed = _boundaryList(raw_changed, changedPointer, violations);
    if (list_changed != null) {
      final decoded_changed = <String>[];
      for (var i = 0; i < list_changed.length; i++) {
        final path_changed = changedPointer + '[$i]';
        final element_changed = _boundaryAs<String>(
          list_changed[i],
          path_changed,
          violations,
        );
        if (element_changed != null) {
          decoded_changed.add(element_changed);
        }
      }
      _changed = decoded_changed;
    }
    if (violations.isNotEmpty) {
      return BoundaryErr<ZfaE2eTreeDiff>(
        targetType: 'ZfaE2eTreeDiff',
        violations: violations,
      );
    }
    return BoundaryOk<ZfaE2eTreeDiff>(
      ZfaE2eTreeDiff.fromTrusted(
        added: _added!,
        removed: _removed!,
        changed: _changed!,
      ),
    );
  }

  Map<String, Object?> toWire({int depth = 0, int maxDepth = 64}) {
    if (depth > maxDepth) {
      throw StateError(
        'max_depth_exceeded: depth $depth > maxDepth $maxDepth while encoding ZfaE2eTreeDiff',
      );
    }
    final map = <String, Object?>{};
    map['added'] = this.added;
    map['removed'] = this.removed;
    map['changed'] = this.changed;
    return map;
  }

  static ZorphyBoundaryResult<ZfaE2eTreeDiff> fromJson(
    Map<String, dynamic> json,
  ) {
    return ZfaE2eTreeDiff.fromWire(json);
  }

  Map<String, dynamic> toJson() {
    return toWire();
  }

  /// Resolves a JSON Pointer into a [ZorphyLens] over [ZfaE2eTreeDiff].
  ///
  /// One switch step per segment, so a pointer costs O(depth)
  /// — no regex, no mirrors, no reflective lookup.
  ///
  /// A pointer this node does not carry answers `null`.
  static ZorphyLens<ZfaE2eTreeDiff, Object?>? resolvePath(String pointer) {
    return switch (pointer) {
      addedPointer => ZorphyLens<ZfaE2eTreeDiff, Object?>(
        path: addedPointer,
        get: (root) => root.added,
        set: (root, value) => root.copyWith(added: value as List<String>),
      ),
      removedPointer => ZorphyLens<ZfaE2eTreeDiff, Object?>(
        path: removedPointer,
        get: (root) => root.removed,
        set: (root, value) => root.copyWith(removed: value as List<String>),
      ),
      changedPointer => ZorphyLens<ZfaE2eTreeDiff, Object?>(
        path: changedPointer,
        get: (root) => root.changed,
        set: (root, value) => root.copyWith(changed: value as List<String>),
      ),
      _ => null,
    };
  }
}

abstract interface class ZfaE2eTreeDiffCopyWith {
  ZfaE2eTreeDiff call({
    List<String>? added,
    List<String>? removed,
    List<String>? changed,
  });
}

final class _ZfaE2eTreeDiffCopyWith implements ZfaE2eTreeDiffCopyWith {
  const _ZfaE2eTreeDiffCopyWith(this._value);

  final ZfaE2eTreeDiff _value;

  @override
  ZfaE2eTreeDiff call({Object? added, Object? removed, Object? changed}) {
    _value;
    return ZfaE2eTreeDiff.fromTrusted(
      added: added == null ? _value.added : added as List<String>,
      removed: removed == null ? _value.removed : removed as List<String>,
      changed: changed == null ? _value.changed : changed as List<String>,
    );
  }
}

class ZfaE2eTreeDiffMockData {
  ZfaE2eTreeDiffMockData._();

  static ZfaE2eTreeDiff single({int seed = 0, int depth = 0}) {
    return ZfaE2eTreeDiff.fromTrusted(
      added: ['added-${seed}'],
      removed: ['removed-${seed}'],
      changed: ['changed-${seed}'],
    );
  }

  static ZfaE2eTreeDiff? maybeSingle({int seed = 0, int depth = 0}) {
    try {
      return single(seed: seed, depth: depth);
    } on UnsupportedError {
      return null;
    }
  }

  static List<ZfaE2eTreeDiff> list({int count = 10}) {
    return List<ZfaE2eTreeDiff>.generate(count, (index) => single(seed: index));
  }
}

String _boundaryDescribe(Object? value) {
  if (value == null) {
    return 'null';
  }
  final text = value.toString();
  final clipped = text.length > 60 ? '${text.substring(0, 60)}…' : text;
  return '${value.runtimeType} ("$clipped")';
}

List<FieldViolation> _boundaryPrefix(
  List<FieldViolation> violations,
  String path,
) {
  return violations
      .map(
        (violation) => FieldViolation(
          path: path + violation.path,
          expected: violation.expected,
          actual: violation.actual,
          code: violation.code,
        ),
      )
      .toList();
}

T? _boundaryAs<T>(Object? value, String path, List<FieldViolation> violations) {
  if (value is T) {
    return value;
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: '$T',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

Map<String, Object?>? _boundaryObject(
  Object? value,
  String path,
  List<FieldViolation> violations,
) {
  if (value is Map<String, Object?>) {
    return value;
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: 'Map<String, Object?>',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

List<Object?>? _boundaryList(
  Object? value,
  String path,
  List<FieldViolation> violations,
) {
  if (value is List<Object?>) {
    return value;
  }
  if (value is List) {
    return List<Object?>.of(value);
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: 'List<Object?>',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

double? _boundaryDouble(
  Object? value,
  String path,
  List<FieldViolation> violations,
) {
  if (value is double) {
    return value;
  }
  if (value is num) {
    return value.toDouble();
  }
  violations.add(
    FieldViolation(
      path: path,
      expected: 'double',
      actual: _boundaryDescribe(value),
    ),
  );
  return null;
}

/// Typed lenses over [ZfaE2eRect] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `ZfaE2eRect.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class ZfaE2eRectLenses {
  const ZfaE2eRectLenses();

  ZorphyLens<ZfaE2eRect, double> get left =>
      const ZorphyLens<ZfaE2eRect, double>(
        path: ZfaE2eRect.leftPointer,
        get: _getLeft,
        set: _setLeft,
      );

  static double _getLeft(ZfaE2eRect root) => root.left;

  static ZfaE2eRect _setLeft(ZfaE2eRect root, double value) =>
      root.copyWith(left: value);

  ZorphyLens<ZfaE2eRect, double> get top =>
      const ZorphyLens<ZfaE2eRect, double>(
        path: ZfaE2eRect.topPointer,
        get: _getTop,
        set: _setTop,
      );

  static double _getTop(ZfaE2eRect root) => root.top;

  static ZfaE2eRect _setTop(ZfaE2eRect root, double value) =>
      root.copyWith(top: value);

  ZorphyLens<ZfaE2eRect, double> get width =>
      const ZorphyLens<ZfaE2eRect, double>(
        path: ZfaE2eRect.widthPointer,
        get: _getWidth,
        set: _setWidth,
      );

  static double _getWidth(ZfaE2eRect root) => root.width;

  static ZfaE2eRect _setWidth(ZfaE2eRect root, double value) =>
      root.copyWith(width: value);

  ZorphyLens<ZfaE2eRect, double> get height =>
      const ZorphyLens<ZfaE2eRect, double>(
        path: ZfaE2eRect.heightPointer,
        get: _getHeight,
        set: _setHeight,
      );

  static double _getHeight(ZfaE2eRect root) => root.height;

  static ZfaE2eRect _setHeight(ZfaE2eRect root, double value) =>
      root.copyWith(height: value);
}

/// Typed lenses over [ZfaE2eNode] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `ZfaE2eNode.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class ZfaE2eNodeLenses {
  const ZfaE2eNodeLenses();

  ZorphyLens<ZfaE2eNode, String> get contractId =>
      const ZorphyLens<ZfaE2eNode, String>(
        path: ZfaE2eNode.contractIdPointer,
        get: _getContractId,
        set: _setContractId,
      );

  static String _getContractId(ZfaE2eNode root) => root.contractId;

  static ZfaE2eNode _setContractId(ZfaE2eNode root, String value) =>
      root.copyWith(contractId: value);

  ZorphyLens<ZfaE2eNode, String?> get text =>
      const ZorphyLens<ZfaE2eNode, String?>(
        path: ZfaE2eNode.textPointer,
        get: _getText,
        set: _setText,
      );

  static String? _getText(ZfaE2eNode root) => root.text;

  static ZfaE2eNode _setText(ZfaE2eNode root, String? value) =>
      root.copyWith(text: value);

  ZorphyLens<ZfaE2eNode, Object?> get value =>
      const ZorphyLens<ZfaE2eNode, Object?>(
        path: ZfaE2eNode.valuePointer,
        get: _getValue,
        set: _setValue,
      );

  static Object? _getValue(ZfaE2eNode root) => root.value;

  static ZfaE2eNode _setValue(ZfaE2eNode root, Object? value) =>
      root.copyWith(value: value);

  ZorphyLens<ZfaE2eNode, bool> get enabled =>
      const ZorphyLens<ZfaE2eNode, bool>(
        path: ZfaE2eNode.enabledPointer,
        get: _getEnabled,
        set: _setEnabled,
      );

  static bool _getEnabled(ZfaE2eNode root) => root.enabled;

  static ZfaE2eNode _setEnabled(ZfaE2eNode root, bool value) =>
      root.copyWith(enabled: value);

  ZorphyLens<ZfaE2eNode, bool> get visible =>
      const ZorphyLens<ZfaE2eNode, bool>(
        path: ZfaE2eNode.visiblePointer,
        get: _getVisible,
        set: _setVisible,
      );

  static bool _getVisible(ZfaE2eNode root) => root.visible;

  static ZfaE2eNode _setVisible(ZfaE2eNode root, bool value) =>
      root.copyWith(visible: value);

  ZorphyLens<ZfaE2eNode, ZfaE2eRect?> get bounds =>
      const ZorphyLens<ZfaE2eNode, ZfaE2eRect?>(
        path: ZfaE2eNode.boundsPointer,
        get: _getBounds,
        set: _setBounds,
      );

  static ZfaE2eRect? _getBounds(ZfaE2eNode root) => root.bounds;

  static ZfaE2eNode _setBounds(ZfaE2eNode root, ZfaE2eRect? value) =>
      root.copyWith(bounds: value);

  ZorphyLens<ZfaE2eNode, List<ZfaE2eNode>> get children =>
      const ZorphyLens<ZfaE2eNode, List<ZfaE2eNode>>(
        path: ZfaE2eNode.childrenPointer,
        get: _getChildren,
        set: _setChildren,
      );

  static List<ZfaE2eNode> _getChildren(ZfaE2eNode root) => root.children;

  static ZfaE2eNode _setChildren(ZfaE2eNode root, List<ZfaE2eNode> value) =>
      root.copyWith(children: value);
}

/// Typed lenses over [ZfaE2eTreeDiff] — one per writable field.
///
/// Compose with `then` to reach a nested value:
/// `ZfaE2eTreeDiff.lenses.<field>.then(<Nested>.lenses.<leaf>)`.
final class ZfaE2eTreeDiffLenses {
  const ZfaE2eTreeDiffLenses();

  ZorphyLens<ZfaE2eTreeDiff, List<String>> get added =>
      const ZorphyLens<ZfaE2eTreeDiff, List<String>>(
        path: ZfaE2eTreeDiff.addedPointer,
        get: _getAdded,
        set: _setAdded,
      );

  static List<String> _getAdded(ZfaE2eTreeDiff root) => root.added;

  static ZfaE2eTreeDiff _setAdded(ZfaE2eTreeDiff root, List<String> value) =>
      root.copyWith(added: value);

  ZorphyLens<ZfaE2eTreeDiff, List<String>> get removed =>
      const ZorphyLens<ZfaE2eTreeDiff, List<String>>(
        path: ZfaE2eTreeDiff.removedPointer,
        get: _getRemoved,
        set: _setRemoved,
      );

  static List<String> _getRemoved(ZfaE2eTreeDiff root) => root.removed;

  static ZfaE2eTreeDiff _setRemoved(ZfaE2eTreeDiff root, List<String> value) =>
      root.copyWith(removed: value);

  ZorphyLens<ZfaE2eTreeDiff, List<String>> get changed =>
      const ZorphyLens<ZfaE2eTreeDiff, List<String>>(
        path: ZfaE2eTreeDiff.changedPointer,
        get: _getChanged,
        set: _setChanged,
      );

  static List<String> _getChanged(ZfaE2eTreeDiff root) => root.changed;

  static ZfaE2eTreeDiff _setChanged(ZfaE2eTreeDiff root, List<String> value) =>
      root.copyWith(changed: value);
}

/// Typed field descriptors over [ZfaE2eRect] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `ZfaE2eRectFields.all`.
abstract final class ZfaE2eRectFields {
  static const ZorphyField<ZfaE2eRect, double> left =
      ZorphyField<ZfaE2eRect, double>(
        name: 'left',
        jsonKey: 'left',
        pointer: ZfaE2eRect.leftPointer,
        get: _getLeft,
        set: _setLeft,
      );

  static const ZorphyField<ZfaE2eRect, double> top =
      ZorphyField<ZfaE2eRect, double>(
        name: 'top',
        jsonKey: 'top',
        pointer: ZfaE2eRect.topPointer,
        get: _getTop,
        set: _setTop,
      );

  static const ZorphyField<ZfaE2eRect, double> width =
      ZorphyField<ZfaE2eRect, double>(
        name: 'width',
        jsonKey: 'width',
        pointer: ZfaE2eRect.widthPointer,
        get: _getWidth,
        set: _setWidth,
      );

  static const ZorphyField<ZfaE2eRect, double> height =
      ZorphyField<ZfaE2eRect, double>(
        name: 'height',
        jsonKey: 'height',
        pointer: ZfaE2eRect.heightPointer,
        get: _getHeight,
        set: _setHeight,
      );

  static final List<ZorphyField<ZfaE2eRect, Object?>> all = List.unmodifiable([
    left.asObject,
    top.asObject,
    width.asObject,
    height.asObject,
  ]);

  static double _getLeft(ZfaE2eRect root) => root.left;

  static ZfaE2eRect _setLeft(ZfaE2eRect root, double value) =>
      root.copyWith(left: value);

  static double _getTop(ZfaE2eRect root) => root.top;

  static ZfaE2eRect _setTop(ZfaE2eRect root, double value) =>
      root.copyWith(top: value);

  static double _getWidth(ZfaE2eRect root) => root.width;

  static ZfaE2eRect _setWidth(ZfaE2eRect root, double value) =>
      root.copyWith(width: value);

  static double _getHeight(ZfaE2eRect root) => root.height;

  static ZfaE2eRect _setHeight(ZfaE2eRect root, double value) =>
      root.copyWith(height: value);
}

/// Typed field descriptors over [ZfaE2eNode] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `ZfaE2eNodeFields.all`.
abstract final class ZfaE2eNodeFields {
  static const ZorphyField<ZfaE2eNode, String> contractId =
      ZorphyField<ZfaE2eNode, String>(
        name: 'contractId',
        jsonKey: 'contractId',
        pointer: ZfaE2eNode.contractIdPointer,
        get: _getContractId,
        set: _setContractId,
      );

  static const ZorphyField<ZfaE2eNode, String?> text =
      ZorphyField<ZfaE2eNode, String?>(
        name: 'text',
        jsonKey: 'text',
        pointer: ZfaE2eNode.textPointer,
        get: _getText,
        set: _setText,
      );

  static const ZorphyField<ZfaE2eNode, Object?> value =
      ZorphyField<ZfaE2eNode, Object?>(
        name: 'value',
        jsonKey: 'value',
        pointer: ZfaE2eNode.valuePointer,
        get: _getValue,
        set: _setValue,
      );

  static const ZorphyField<ZfaE2eNode, bool> enabled =
      ZorphyField<ZfaE2eNode, bool>(
        name: 'enabled',
        jsonKey: 'enabled',
        pointer: ZfaE2eNode.enabledPointer,
        get: _getEnabled,
        set: _setEnabled,
      );

  static const ZorphyField<ZfaE2eNode, bool> visible =
      ZorphyField<ZfaE2eNode, bool>(
        name: 'visible',
        jsonKey: 'visible',
        pointer: ZfaE2eNode.visiblePointer,
        get: _getVisible,
        set: _setVisible,
      );

  static const ZorphyField<ZfaE2eNode, ZfaE2eRect?> bounds =
      ZorphyField<ZfaE2eNode, ZfaE2eRect?>(
        name: 'bounds',
        jsonKey: 'bounds',
        pointer: ZfaE2eNode.boundsPointer,
        get: _getBounds,
        set: _setBounds,
      );

  static const ZorphyField<ZfaE2eNode, List<ZfaE2eNode>> children =
      ZorphyField<ZfaE2eNode, List<ZfaE2eNode>>(
        name: 'children',
        jsonKey: 'children',
        pointer: ZfaE2eNode.childrenPointer,
        get: _getChildren,
        set: _setChildren,
      );

  static final List<ZorphyField<ZfaE2eNode, Object?>> all = List.unmodifiable([
    contractId.asObject,
    text.asObject,
    value.asObject,
    enabled.asObject,
    visible.asObject,
    bounds.asObject,
    children.asObject,
  ]);

  static String _getContractId(ZfaE2eNode root) => root.contractId;

  static ZfaE2eNode _setContractId(ZfaE2eNode root, String value) =>
      root.copyWith(contractId: value);

  static String? _getText(ZfaE2eNode root) => root.text;

  static ZfaE2eNode _setText(ZfaE2eNode root, String? value) =>
      root.copyWith(text: value);

  static Object? _getValue(ZfaE2eNode root) => root.value;

  static ZfaE2eNode _setValue(ZfaE2eNode root, Object? value) =>
      root.copyWith(value: value);

  static bool _getEnabled(ZfaE2eNode root) => root.enabled;

  static ZfaE2eNode _setEnabled(ZfaE2eNode root, bool value) =>
      root.copyWith(enabled: value);

  static bool _getVisible(ZfaE2eNode root) => root.visible;

  static ZfaE2eNode _setVisible(ZfaE2eNode root, bool value) =>
      root.copyWith(visible: value);

  static ZfaE2eRect? _getBounds(ZfaE2eNode root) => root.bounds;

  static ZfaE2eNode _setBounds(ZfaE2eNode root, ZfaE2eRect? value) =>
      root.copyWith(bounds: value);

  static List<ZfaE2eNode> _getChildren(ZfaE2eNode root) => root.children;

  static ZfaE2eNode _setChildren(ZfaE2eNode root, List<ZfaE2eNode> value) =>
      root.copyWith(children: value);
}

/// Typed field descriptors over [ZfaE2eTreeDiff] — one
/// `ZorphyField` per payload field, inherited fields
/// included (issue #247).
///
/// Query with the predicate methods, sort with `asc` /
/// `desc`, resolve wire pointers through
/// `ZfaE2eTreeDiffFields.all`.
abstract final class ZfaE2eTreeDiffFields {
  static const ZorphyField<ZfaE2eTreeDiff, List<String>> added =
      ZorphyField<ZfaE2eTreeDiff, List<String>>(
        name: 'added',
        jsonKey: 'added',
        pointer: ZfaE2eTreeDiff.addedPointer,
        get: _getAdded,
        set: _setAdded,
      );

  static const ZorphyField<ZfaE2eTreeDiff, List<String>> removed =
      ZorphyField<ZfaE2eTreeDiff, List<String>>(
        name: 'removed',
        jsonKey: 'removed',
        pointer: ZfaE2eTreeDiff.removedPointer,
        get: _getRemoved,
        set: _setRemoved,
      );

  static const ZorphyField<ZfaE2eTreeDiff, List<String>> changed =
      ZorphyField<ZfaE2eTreeDiff, List<String>>(
        name: 'changed',
        jsonKey: 'changed',
        pointer: ZfaE2eTreeDiff.changedPointer,
        get: _getChanged,
        set: _setChanged,
      );

  static final List<ZorphyField<ZfaE2eTreeDiff, Object?>> all =
      List.unmodifiable([added.asObject, removed.asObject, changed.asObject]);

  static List<String> _getAdded(ZfaE2eTreeDiff root) => root.added;

  static ZfaE2eTreeDiff _setAdded(ZfaE2eTreeDiff root, List<String> value) =>
      root.copyWith(added: value);

  static List<String> _getRemoved(ZfaE2eTreeDiff root) => root.removed;

  static ZfaE2eTreeDiff _setRemoved(ZfaE2eTreeDiff root, List<String> value) =>
      root.copyWith(removed: value);

  static List<String> _getChanged(ZfaE2eTreeDiff root) => root.changed;

  static ZfaE2eTreeDiff _setChanged(ZfaE2eTreeDiff root, List<String> value) =>
      root.copyWith(changed: value);
}

/// The reflection-free value descriptor for [ZfaE2eRect] (arrrrny/zorphy#1167).
final class _ZfaE2eRectDescriptor implements ZorphyValueDescriptor<ZfaE2eRect> {
  const _ZfaE2eRectDescriptor._();

  String get typeName {
    return 'ZfaE2eRect';
  }

  List<Field<ZfaE2eRect, Object?>> get fields {
    return [
      Field<ZfaE2eRect, Object?>(
        'left',
        (entity) => entity.left,
        (entity, value) => entity.copyWith(left: value as double),
      ),
      Field<ZfaE2eRect, Object?>(
        'top',
        (entity) => entity.top,
        (entity, value) => entity.copyWith(top: value as double),
      ),
      Field<ZfaE2eRect, Object?>(
        'width',
        (entity) => entity.width,
        (entity, value) => entity.copyWith(width: value as double),
      ),
      Field<ZfaE2eRect, Object?>(
        'height',
        (entity) => entity.height,
        (entity, value) => entity.copyWith(height: value as double),
      ),
    ];
  }

  Map<String, Object?> toWire(ZfaE2eRect entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<ZfaE2eRect> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return ZfaE2eRect.fromWire(raw, mode: mode);
  }

  Field<ZfaE2eRect, Object?>? fieldByPath(String jsonPointer) {
    final name = jsonPointer.startsWith('/')
        ? jsonPointer.substring(1)
        : jsonPointer;
    for (final field in fields) {
      if (field.name == name) return field;
    }
    return null;
  }
}

/// The reflection-free value descriptor for [ZfaE2eNode] (arrrrny/zorphy#1167).
final class _ZfaE2eNodeDescriptor implements ZorphyValueDescriptor<ZfaE2eNode> {
  const _ZfaE2eNodeDescriptor._();

  String get typeName {
    return 'ZfaE2eNode';
  }

  List<Field<ZfaE2eNode, Object?>> get fields {
    return [
      Field<ZfaE2eNode, Object?>(
        'contractId',
        (entity) => entity.contractId,
        (entity, value) => entity.copyWith(contractId: value as String),
      ),
      Field<ZfaE2eNode, Object?>(
        'text',
        (entity) => entity.text,
        (entity, value) => entity.copyWith(text: value as String?),
      ),
      Field<ZfaE2eNode, Object?>(
        'value',
        (entity) => entity.value,
        (entity, value) => entity.copyWith(value: value),
      ),
      Field<ZfaE2eNode, Object?>(
        'enabled',
        (entity) => entity.enabled,
        (entity, value) => entity.copyWith(enabled: value as bool),
      ),
      Field<ZfaE2eNode, Object?>(
        'visible',
        (entity) => entity.visible,
        (entity, value) => entity.copyWith(visible: value as bool),
      ),
      Field<ZfaE2eNode, Object?>(
        'bounds',
        (entity) => entity.bounds,
        (entity, value) => entity.copyWith(bounds: value as ZfaE2eRect?),
      ),
      Field<ZfaE2eNode, Object?>(
        'children',
        (entity) => entity.children,
        (entity, value) => entity.copyWith(children: value as List<ZfaE2eNode>),
      ),
    ];
  }

  Map<String, Object?> toWire(ZfaE2eNode entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<ZfaE2eNode> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return ZfaE2eNode.fromWire(raw, mode: mode);
  }

  Field<ZfaE2eNode, Object?>? fieldByPath(String jsonPointer) {
    final name = jsonPointer.startsWith('/')
        ? jsonPointer.substring(1)
        : jsonPointer;
    for (final field in fields) {
      if (field.name == name) return field;
    }
    return null;
  }
}

/// The reflection-free value descriptor for [ZfaE2eTreeDiff] (arrrrny/zorphy#1167).
final class _ZfaE2eTreeDiffDescriptor
    implements ZorphyValueDescriptor<ZfaE2eTreeDiff> {
  const _ZfaE2eTreeDiffDescriptor._();

  String get typeName {
    return 'ZfaE2eTreeDiff';
  }

  List<Field<ZfaE2eTreeDiff, Object?>> get fields {
    return [
      Field<ZfaE2eTreeDiff, Object?>(
        'added',
        (entity) => entity.added,
        (entity, value) => entity.copyWith(added: value as List<String>),
      ),
      Field<ZfaE2eTreeDiff, Object?>(
        'removed',
        (entity) => entity.removed,
        (entity, value) => entity.copyWith(removed: value as List<String>),
      ),
      Field<ZfaE2eTreeDiff, Object?>(
        'changed',
        (entity) => entity.changed,
        (entity, value) => entity.copyWith(changed: value as List<String>),
      ),
    ];
  }

  Map<String, Object?> toWire(ZfaE2eTreeDiff entity) {
    return entity.toWire();
  }

  ZorphyBoundaryResult<ZfaE2eTreeDiff> fromWire(
    Map<String, Object?> raw, {
    ZorphyWireMode mode = ZorphyWireMode.tolerant,
  }) {
    return ZfaE2eTreeDiff.fromWire(raw, mode: mode);
  }

  Field<ZfaE2eTreeDiff, Object?>? fieldByPath(String jsonPointer) {
    final name = jsonPointer.startsWith('/')
        ? jsonPointer.substring(1)
        : jsonPointer;
    for (final field in fields) {
      if (field.name == name) return field;
    }
    return null;
  }
}
