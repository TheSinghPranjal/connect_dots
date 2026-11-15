import 'dart:math';

import '../models/cell_type.dart';
import '../models/color_id.dart';
import '../models/endpoint.dart';
import '../models/grid_position.dart';
import '../models/level_definition.dart';

/// Generates deterministic full-board flow puzzles with twisting,
/// interleaved paths.
///
/// Strategy:
/// 1. Build a random Hamiltonian path over the board by running "backbite"
///    moves on a serpentine — this scrambles the rows into a winding path.
/// 2. Walk that path and cut it into color segments. A segment is cut
///    whenever the next cell would touch an earlier cell of the same segment,
///    so no path ever runs alongside itself (no lazy U-bulges, fewer
///    alternative solutions).
/// 3. Reject candidates containing any straight connection (every path must
///    turn at least once), then score the rest by turns, interleaving and
///    endpoint spread and keep the best.
/// 4. Optionally turn path ends / interiors into blocked tiles.
///
/// Late-game boards can also be carved into designed shapes: [wallHoles]
/// removes symmetric 2x2 blocks (walls, notches, inner holes) and the
/// Hamiltonian path is then built on the remaining cells by doubling a random
/// spanning tree of the 2x2 macro-cells, so every shape stays fully solvable.
///
/// The Hamiltonian path is a known solution, so every level is solvable.
class LevelGenerator {
  static const _palette = ColorId.values;

  static const _dirs = [(-1, 0), (1, 0), (0, -1), (0, 1)];

  /// Known solution of the most recent successful [generate] call
  /// (color -> cells from endpoint A to endpoint B).
  Map<ColorId, List<GridPosition>>? lastSolution;

  /// Smallest index distance at which a path may run alongside itself.
  /// 0 = never (classic levels). Late levels allow distant contacts so long
  /// paths can wrap around walls; short U-bulges stay forbidden.
  int _touchGap = 0;

  /// Tiny enclosed pockets turned into blocked tiles during the current
  /// late-game cut (at most [_maxPocketCells]).
  final List<GridPosition> _pockets = [];
  static const _maxPocketCells = 4;

  LevelDefinition? generate({
    required int levelNumber,
    required int rows,
    required int columns,
    required int colorCount,
    required Difficulty difficulty,
    required int seed,
    int blockCount = 0,
    int? targetMoves,
    int? moveLimit,
    int? timeLimitSeconds,
    LevelObjectiveType objective = LevelObjectiveType.normal,
    int requiredBonusNodes = 0,
    int candidates = 8,
    int maxAttempts = 400,
    int wallHoles = 0,
    int minPathLength = 3,
    int turnCap = 6,
  }) {
    final colors = min(colorCount, _palette.length);
    final cells = rows * columns;
    _touchGap = minPathLength > 3 ? 8 : 0;
    final useWalls = wallHoles > 0 && rows.isEven && columns.isEven;
    final holeCells = useWalls ? wallHoles * 4 : 0;
    if (cells - holeCells - blockCount < colors * max(3, minPathLength)) {
      return null;
    }

    _Candidate? best;
    var found = 0;
    for (
      var attempt = 0;
      attempt < maxAttempts && found < candidates;
      attempt++
    ) {
      final rng = Random(seed + attempt * 7919);
      final blocks = <GridPosition>[];
      List<GridPosition> path;
      if (useWalls) {
        final walled = _walledHamiltonian(rows, columns, wallHoles, rng);
        if (walled == null) continue;
        path = walled.$1;
        blocks.addAll(walled.$2);
      } else {
        path = _randomHamiltonian(rows, columns, rng);
      }
      _pockets.clear();
      var segments = _cut(
        path,
        rows,
        columns,
        colors,
        blockCount,
        rng,
        minLen: minPathLength,
      );
      if (segments == null) continue;
      blocks.addAll(_pockets);

      if (blockCount > 0) {
        segments = _placeBlocks(
          segments,
          blocks,
          blockCount,
          colors,
          rng,
          minLen: minPathLength,
        );
        if (segments == null) continue;
      }
      if (segments.length != colors) continue;
      if (!segments.every(_isGoodSegment)) continue;
      if (minPathLength > 3 &&
          segments.any((s) => s.length < minPathLength)) {
        continue;
      }

      final score = _score(segments, rows, columns, turnCap: turnCap);
      found++;
      if (best == null || score > best.score) {
        best = _Candidate(segments, blocks, score, rng.nextInt(1 << 30));
      }
    }
    if (best == null) return null;

    final rng = Random(best.salt);
    final segments = best.segments;
    lastSolution = {
      for (var i = 0; i < segments.length; i++)
        _palette[i]: List.unmodifiable(segments[i]),
    };
    final endpoints = <Endpoint>[];
    for (var i = 0; i < segments.length; i++) {
      final color = _palette[i];
      final seg = segments[i];
      endpoints.add(
        Endpoint(
          id: '${color.name}_a_l$levelNumber',
          color: color,
          position: seg.first,
        ),
      );
      endpoints.add(
        Endpoint(
          id: '${color.name}_b_l$levelNumber',
          color: color,
          position: seg.last,
        ),
      );
    }

    final tiles = <SpecialTile>[];
    if (requiredBonusNodes > 0) {
      final endpointCells = endpoints.map((e) => e.position).toSet();
      final candidatesCells = [
        for (final seg in segments)
          for (final p in seg)
            if (!endpointCells.contains(p)) p,
      ]..shuffle(rng);
      for (
        var i = 0;
        i < requiredBonusNodes && i < candidatesCells.length;
        i++
      ) {
        tiles.add(
          SpecialTile(
            position: candidatesCells[i],
            type: SpecialTileType.bonusNode,
            required: objective == LevelObjectiveType.bonusCollection,
          ),
        );
      }
    }

    return LevelDefinition(
      levelNumber: levelNumber,
      rows: rows,
      columns: columns,
      endpoints: List.unmodifiable(endpoints),
      blockedCells: List.unmodifiable(best.blocks),
      specialTiles: List.unmodifiable(tiles),
      difficulty: difficulty,
      targetMoves: targetMoves ?? segments.length,
      moveLimit: moveLimit,
      timeLimitSeconds: timeLimitSeconds,
      objective: objective,
      requiredBonusNodes: tiles.length,
    );
  }

  // ---------------------------------------------------------------------------
  // Hamiltonian path
  // ---------------------------------------------------------------------------

  /// Random Hamiltonian path via backbite moves starting from a serpentine.
  List<GridPosition> _randomHamiltonian(int rows, int cols, Random rng) {
    final path = <int>[];
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        path.add(r * cols + (r.isEven ? c : cols - 1 - c));
      }
    }
    if (rows == cols && rng.nextBool()) {
      // Column-wise serpentine instead (transpose; square boards only).
      for (var i = 0; i < path.length; i++) {
        final r = path[i] ~/ cols, c = path[i] % cols;
        path[i] = c * cols + r;
      }
    }

    final n = path.length;
    final pos = List<int>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      pos[path[i]] = i;
    }

    void reverse(int from, int to) {
      while (from < to) {
        final a = path[from], b = path[to];
        path[from] = b;
        path[to] = a;
        pos[b] = from;
        pos[a] = to;
        from++;
        to--;
      }
    }

    final iterations = n * 30;
    for (var it = 0; it < iterations; it++) {
      final atTail = rng.nextBool();
      final end = atTail ? path[n - 1] : path[0];
      final r = end ~/ cols, c = end % cols;
      final (dr, dc) = _dirs[rng.nextInt(4)];
      final nr = r + dr, nc = c + dc;
      if (nr < 0 || nc < 0 || nr >= rows || nc >= cols) continue;
      final nIdx = pos[nr * cols + nc];
      if (atTail) {
        if (nIdx == n - 2) continue;
        reverse(nIdx + 1, n - 1);
      } else {
        if (nIdx == 1) continue;
        reverse(0, nIdx - 1);
      }
    }

    return [for (final v in path) GridPosition(v ~/ cols, v % cols)];
  }

  /// Hamiltonian path over a board with symmetric 2x2 holes carved out.
  ///
  /// Returns the path and the hole cells, or null when the carved shape is
  /// disconnected. Each open 2x2 macro-cell starts as a tiny 4-cycle; merging
  /// neighbours along a random spanning tree yields one Hamiltonian cycle over
  /// every open cell, which is then cut open and scrambled with backbite
  /// moves that respect the holes.
  (List<GridPosition>, List<GridPosition>)? _walledHamiltonian(
    int rows,
    int cols,
    int holes,
    Random rng,
  ) {
    final mr = rows ~/ 2, mc = cols ~/ 2;
    final holeMacros = _macroHoles(mr, mc, holes, rng);
    if (holeMacros == null) return null;

    final openMacro = List<bool>.generate(
      mr * mc,
      (i) => !holeMacros.contains(i),
    );
    final open = List<bool>.filled(rows * cols, false);
    for (var m = 0; m < mr * mc; m++) {
      if (!openMacro[m]) continue;
      final r = (m ~/ mc) * 2, c = (m % mc) * 2;
      open[r * cols + c] = true;
      open[r * cols + c + 1] = true;
      open[(r + 1) * cols + c] = true;
      open[(r + 1) * cols + c + 1] = true;
    }

    // Random spanning tree over open macro-cells (randomised DFS).
    final start = [
      for (var m = 0; m < mr * mc; m++)
        if (openMacro[m]) m,
    ];
    final seen = List<bool>.filled(mr * mc, false);
    final tree = <(int, int)>[];
    final stack = [start[rng.nextInt(start.length)]];
    seen[stack.first] = true;
    while (stack.isNotEmpty) {
      final m = stack.last;
      final r = m ~/ mc, c = m % mc;
      final next = <int>[];
      for (final (dr, dc) in _dirs) {
        final nr = r + dr, nc = c + dc;
        if (nr < 0 || nc < 0 || nr >= mr || nc >= mc) continue;
        final n = nr * mc + nc;
        if (openMacro[n] && !seen[n]) next.add(n);
      }
      if (next.isEmpty) {
        stack.removeLast();
        continue;
      }
      final n = next[rng.nextInt(next.length)];
      seen[n] = true;
      tree.add((m, n));
      stack.add(n);
    }
    if (tree.length != start.length - 1) return null; // disconnected shape

    // Build the Hamiltonian cycle as an adjacency list.
    final adj = List.generate(rows * cols, (_) => <int>{});
    void link(int a, int b) {
      adj[a].add(b);
      adj[b].add(a);
    }

    void unlink(int a, int b) {
      adj[a].remove(b);
      adj[b].remove(a);
    }

    (int, int, int, int) corners(int m) {
      final r = (m ~/ mc) * 2, c = (m % mc) * 2;
      final tl = r * cols + c;
      return (tl, tl + 1, tl + cols, tl + cols + 1);
    }

    for (final m in start) {
      final (tl, tr, bl, br) = corners(m);
      link(tl, tr);
      link(tr, br);
      link(br, bl);
      link(bl, tl);
    }
    for (final (x, y) in tree) {
      final a = min(x, y), b = max(x, y);
      final (atl, atr, abl, abr) = corners(a);
      final (btl, btr, bbl, bbr) = corners(b);
      if (b == a + 1) {
        // a left of b
        unlink(atr, abr);
        unlink(btl, bbl);
        link(atr, btl);
        link(abr, bbl);
      } else {
        // a above b
        unlink(abl, abr);
        unlink(btl, btr);
        link(abl, btl);
        link(abr, btr);
      }
    }

    final path = <int>[];
    final first = start.first;
    var prev = -1;
    var cur = corners(first).$1;
    final total = start.length * 4;
    while (path.length < total) {
      path.add(cur);
      final nxt = adj[cur].firstWhere((v) => v != prev, orElse: () => -1);
      if (nxt < 0) return null;
      prev = cur;
      cur = nxt;
    }
    if (path.toSet().length != total) return null;

    // Backbite scramble restricted to open cells.
    final n = path.length;
    final pos = List<int>.filled(rows * cols, -1);
    for (var i = 0; i < n; i++) {
      pos[path[i]] = i;
    }

    void reverse(int from, int to) {
      while (from < to) {
        final a = path[from], b = path[to];
        path[from] = b;
        path[to] = a;
        pos[b] = from;
        pos[a] = to;
        from++;
        to--;
      }
    }

    final iterations = n * 40;
    for (var it = 0; it < iterations; it++) {
      final atTail = rng.nextBool();
      final end = atTail ? path[n - 1] : path[0];
      final r = end ~/ cols, c = end % cols;
      final (dr, dc) = _dirs[rng.nextInt(4)];
      final nr = r + dr, nc = c + dc;
      if (nr < 0 || nc < 0 || nr >= rows || nc >= cols) continue;
      if (!open[nr * cols + nc]) continue;
      final nIdx = pos[nr * cols + nc];
      if (atTail) {
        if (nIdx == n - 2) continue;
        reverse(nIdx + 1, n - 1);
      } else {
        if (nIdx == 1) continue;
        reverse(0, nIdx - 1);
      }
    }

    final holeCells = <GridPosition>[
      for (var i = 0; i < rows * cols; i++)
        if (!open[i]) GridPosition(i ~/ cols, i % cols),
    ];
    return (
      [for (final v in path) GridPosition(v ~/ cols, v % cols)],
      holeCells,
    );
  }

  /// Picks roughly [count] macro-cells to carve out, mirrored with a random
  /// symmetry so boards look designed (walls, notches, inner rooms).
  Set<int>? _macroHoles(int mr, int mc, int count, Random rng) {
    final symmetry = rng.nextInt(4);
    for (var tries = 0; tries < 30; tries++) {
      final holes = <int>{};
      var guard = 0;
      while (holes.length < count && guard++ < count * 10) {
        final r = rng.nextInt(mr), c = rng.nextInt(mc);
        final images = <(int, int)>{(r, c)};
        switch (symmetry) {
          case 0: // left/right mirror
            images.add((r, mc - 1 - c));
          case 1: // top/bottom mirror
            images.add((mr - 1 - r, c));
          case 2: // 180° rotation
            images.add((mr - 1 - r, mc - 1 - c));
          default: // four-fold mirror
            images
              ..add((r, mc - 1 - c))
              ..add((mr - 1 - r, c))
              ..add((mr - 1 - r, mc - 1 - c));
        }
        if (holes.length + images.length > count + 1) continue;
        for (final (ir, ic) in images) {
          holes.add(ir * mc + ic);
        }
      }
      if (holes.isEmpty) continue;
      // Keep the open area connected.
      final open = mr * mc - holes.length;
      final first = List<int>.generate(
        mr * mc,
        (i) => i,
      ).firstWhere((i) => !holes.contains(i));
      final seen = <int>{first};
      final queue = [first];
      while (queue.isNotEmpty) {
        final m = queue.removeLast();
        final r = m ~/ mc, c = m % mc;
        for (final (dr, dc) in _dirs) {
          final nr = r + dr, nc = c + dc;
          if (nr < 0 || nc < 0 || nr >= mr || nc >= mc) continue;
          final n = nr * mc + nc;
          if (holes.contains(n) || !seen.add(n)) continue;
          queue.add(n);
        }
      }
      if (seen.length == open) return holes;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Cutting the path into colors
  // ---------------------------------------------------------------------------

  /// Walks the Hamiltonian path, starting a new segment whenever extending
  /// the current one would make it touch itself or exceed its length budget.
  List<List<GridPosition>>? _cut(
    List<GridPosition> path,
    int rows,
    int cols,
    int colors,
    int blockCount,
    Random rng, {
    int minLen = 3,
  }) {
    final owner = List<int>.filled(rows * cols, -1);
    final segments = <List<GridPosition>>[];
    final avg = path.length / colors;
    var current = <GridPosition>[];
    var maxLen = _budget(avg, rng);

    for (final p in path) {
      var startNew = current.isEmpty;
      if (!startNew) {
        final last = current.last;
        final id = segments.length;
        var touches = false;
        for (final (dr, dc) in _dirs) {
          final q = GridPosition(p.row + dr, p.column + dc);
          if (q == last || !q.isInside(rows, cols)) continue;
          if (owner[q.row * cols + q.column] == id) {
            touches = true;
            break;
          }
        }
        if (touches || current.length >= maxLen) startNew = true;
      }
      if (startNew && current.isNotEmpty) {
        segments.add(current);
        current = <GridPosition>[];
        maxLen = _budget(avg, rng);
      }
      current.add(p);
      owner[p.row * cols + p.column] = segments.length;
    }
    if (current.isNotEmpty) segments.add(current);

    if (minLen > 3) {
      // Late-game: absorb every short stub into a neighbouring path.
      if (!_mergeFlexible(segments, colors, minLen)) return null;
      while (segments.length < colors) {
        if (!_splitLongest(segments, rng, minLen: minLen)) return null;
      }
      return segments;
    }

    if (segments.length > colors) {
      if (!_mergeDown(segments, colors, rows, cols)) return null;
    }
    while (segments.length < colors) {
      if (!_splitLongest(segments, rng)) return null;
    }
    return segments;
  }

  int _budget(double avg, Random rng) =>
      max(3, (avg * (0.7 + rng.nextDouble() * 0.9)).round());

  /// Merges consecutive segments (whose ends meet along the Hamiltonian path)
  /// when the union stays non-self-touching.
  bool _mergeDown(
    List<List<GridPosition>> segments,
    int target,
    int rows,
    int cols,
  ) {
    while (segments.length > target) {
      var bestIdx = -1;
      var bestLen = 1 << 30;
      for (var i = 0; i < segments.length - 1; i++) {
        final merged = [...segments[i], ...segments[i + 1]];
        if (_selfTouches(merged)) continue;
        if (merged.length < bestLen) {
          bestLen = merged.length;
          bestIdx = i;
        }
      }
      if (bestIdx < 0) return false;
      segments[bestIdx] = [...segments[bestIdx], ...segments[bestIdx + 1]];
      segments.removeAt(bestIdx + 1);
    }
    return true;
  }

  /// Splits the longest segment into two halves that each still turn.
  bool _splitLongest(
    List<List<GridPosition>> segments,
    Random rng, {
    int minLen = 3,
  }) {
    final order = List<int>.generate(segments.length, (i) => i)
      ..sort((a, b) => segments[b].length.compareTo(segments[a].length));
    for (final idx in order) {
      final seg = segments[idx];
      if (seg.length < minLen * 2) return false;
      final cuts = [for (var k = minLen; k <= seg.length - minLen; k++) k]
        ..shuffle(rng);
      cuts.sort(
        (a, b) =>
            ((a - seg.length / 2).abs()).compareTo((b - seg.length / 2).abs()),
      );
      for (final k in cuts.take(6)) {
        final left = seg.sublist(0, k), right = seg.sublist(k);
        if (_turns(left) > 0 && _turns(right) > 0) {
          segments[idx] = left;
          segments.insert(idx + 1, right);
          return true;
        }
      }
    }
    return false;
  }

  /// Joins any two segments whose ends are grid-adjacent (not only ones that
  /// were consecutive on the Hamiltonian path) until no segment is shorter
  /// than [minLen] and there are at most [target] segments. Always merges the
  /// pair giving the shortest result, which keeps path lengths balanced.
  bool _mergeFlexible(
    List<List<GridPosition>> segments,
    int target,
    int minLen,
  ) {
    bool adjacent(GridPosition a, GridPosition b) =>
        (a.row - b.row).abs() + (a.column - b.column).abs() == 1;

    while (true) {
      final hasShort = segments.any((s) => s.length < minLen);
      if (!hasShort && segments.length <= target) return true;

      List<GridPosition>? best;
      var bestI = -1, bestJ = -1;
      for (var i = 0; i < segments.length; i++) {
        final a = segments[i];
        for (var j = i + 1; j < segments.length; j++) {
          final b = segments[j];
          if (hasShort && a.length >= minLen && b.length >= minLen) continue;
          final len = a.length + b.length;
          if (best != null && len >= best.length) continue;
          // Try the four end-to-end orientations.
          List<GridPosition>? merged;
          if (adjacent(a.last, b.first)) {
            merged = [...a, ...b];
          } else if (adjacent(a.last, b.last)) {
            merged = [...a, ...b.reversed];
          } else if (adjacent(a.first, b.last)) {
            merged = [...b, ...a];
          } else if (adjacent(a.first, b.first)) {
            merged = [...a.reversed, ...b];
          }
          if (merged == null || _selfTouches(merged)) continue;
          best = merged;
          bestI = i;
          bestJ = j;
        }
      }
      if (best != null) {
        segments[bestI] = best;
        segments.removeAt(bestJ);
        continue;
      }
      // Nothing merges whole: dissolve stubs (or, when there are still too
      // many paths, the shortest path) cell by cell into their neighbours.
      var shedBelow = minLen;
      if (!hasShort) {
        shedBelow = segments.map((s) => s.length).reduce(min) + 1;
      }
      if (_shedEndCell(segments, shedBelow, adjacent)) continue;
      // A 1–2 cell pocket boxed in by other paths' middles: wall it off.
      final stub = segments.indexWhere((s) => s.length <= 2);
      if (!hasShort ||
          stub < 0 ||
          _pockets.length + segments[stub].length > _maxPocketCells) {
        return false;
      }
      _pockets.addAll(segments.removeAt(stub));
    }
  }

  /// Moves one end cell of a short segment onto the adjacent end of another
  /// segment (when that keeps the receiver non-self-touching). Repeating this
  /// dissolves stubs that cannot be merged whole.
  bool _shedEndCell(
    List<List<GridPosition>> segments,
    int minLen,
    bool Function(GridPosition, GridPosition) adjacent,
  ) {
    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      if (s.length >= minLen) continue;
      for (final fromStart in [true, false]) {
        final cell = fromStart ? s.first : s.last;
        for (var j = 0; j < segments.length; j++) {
          final t = segments[j];
          // Only give to an equal-or-longer path: guarantees progress (the
          // sum of squared lengths strictly grows), so this never ping-pongs.
          if (j == i || t.length < s.length) continue;
          List<GridPosition>? grown;
          if (adjacent(t.last, cell)) {
            grown = [...t, cell];
          } else if (adjacent(t.first, cell)) {
            grown = [cell, ...t];
          }
          if (grown == null || _selfTouches(grown)) continue;
          segments[j] = grown;
          if (s.length == 1) {
            segments.removeAt(i);
          } else {
            segments[i] = fromStart ? s.sublist(1) : s.sublist(0, s.length - 1);
          }
          return true;
        }
      }
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // Blocked tiles
  // ---------------------------------------------------------------------------

  /// Turns cells into blocked tiles while keeping the solution intact.
  /// Prefers trimming path ends (keeps color count); otherwise removes an
  /// interior cell and merges/splits as needed.
  List<List<GridPosition>>? _placeBlocks(
    List<List<GridPosition>> segments,
    List<GridPosition> blocks,
    int count,
    int colors,
    Random rng, {
    int minLen = 3,
  }) {
    final segs = segments.map((s) => List<GridPosition>.from(s)).toList();
    final target = blocks.length + count;
    var guard = 0;
    while (blocks.length < target && guard++ < count * 20) {
      final i = rng.nextInt(segs.length);
      final seg = segs[i];
      if (seg.length <= max(4, minLen)) continue;
      final fromStart = rng.nextBool();
      final trimmed = fromStart
          ? seg.sublist(1)
          : seg.sublist(0, seg.length - 1);
      if (_turns(trimmed) == 0) continue;
      // Avoid clumping blocks at the very border corners too much.
      final cell = fromStart ? seg.first : seg.last;
      blocks.add(cell);
      segs[i] = trimmed;
    }
    if (blocks.length < target) return null;
    return segs;
  }

  // ---------------------------------------------------------------------------
  // Quality
  // ---------------------------------------------------------------------------

  bool _isGoodSegment(List<GridPosition> seg) =>
      seg.length >= 3 && _turns(seg) >= 1 && !_selfTouches(seg);

  int _turns(List<GridPosition> seg) {
    var turns = 0;
    for (var i = 1; i < seg.length - 1; i++) {
      final a = seg[i - 1], b = seg[i], c = seg[i + 1];
      final d1r = b.row - a.row, d1c = b.column - a.column;
      final d2r = c.row - b.row, d2c = c.column - b.column;
      if (d1r != d2r || d1c != d2c) turns++;
    }
    return turns;
  }

  bool _selfTouches(List<GridPosition> seg) {
    // Segments are small; a pairwise scan beats hashing GridPositions.
    final last = seg.length - 1;
    for (var i = 0; i < seg.length; i++) {
      final p = seg[i];
      for (var j = i + 2; j < seg.length; j++) {
        // Distant interior contacts are allowed in late levels; contacts
        // touching an endpoint never are (they'd allow a shortcut finish).
        if (_touchGap > 0 && j - i >= _touchGap && i != 0 && j != last) {
          continue;
        }
        final q = seg[j];
        if ((p.row - q.row).abs() + (p.column - q.column).abs() == 1) {
          return true;
        }
      }
    }
    return false;
  }

  /// Higher = harder-looking: more turns, paths that wind around each other,
  /// endpoints far apart, few trivially short links.
  double _score(
    List<List<GridPosition>> segs,
    int rows,
    int cols, {
    int turnCap = 6,
  }) {
    var score = 0.0;
    final boxes = <(int, int, int, int)>[];
    for (final s in segs) {
      final t = _turns(s);
      score += min(t, turnCap) * 1.0;
      if (s.length <= 3) score -= 3;
      if (t == 1) score -= 1.5;
      final a = s.first, b = s.last;
      final manhattan = (a.row - b.row).abs() + (a.column - b.column).abs();
      // Path much longer than the direct distance = it detours around others.
      score += min(turnCap / 2, (s.length - 1 - manhattan) / 2);
      var r0 = rows, r1 = 0, c0 = cols, c1 = 0;
      for (final p in s) {
        r0 = min(r0, p.row);
        r1 = max(r1, p.row);
        c0 = min(c0, p.column);
        c1 = max(c1, p.column);
      }
      boxes.add((r0, r1, c0, c1));
    }
    // Interleaving: other paths' endpoints sitting inside a path's box.
    for (var i = 0; i < segs.length; i++) {
      final (r0, r1, c0, c1) = boxes[i];
      for (var j = 0; j < segs.length; j++) {
        if (i == j) continue;
        for (final e in [segs[j].first, segs[j].last]) {
          if (e.row > r0 && e.row < r1 && e.column > c0 && e.column < c1) {
            score += 0.6;
          }
        }
      }
    }
    // Penalize very uneven length distributions (one giant + many stubs).
    final lens = segs.map((s) => s.length).toList()..sort();
    if (lens.last > lens.first * 6) score -= 4;
    return score / segs.length;
  }
}

class _Candidate {
  _Candidate(this.segments, this.blocks, this.score, this.salt);

  final List<List<GridPosition>> segments;
  final List<GridPosition> blocks;
  final double score;
  final int salt;
}
