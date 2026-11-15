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
/// The Hamiltonian path is a known solution, so every level is solvable.
class LevelGenerator {
  static const _palette = ColorId.values;

  static const _dirs = [(-1, 0), (1, 0), (0, -1), (0, 1)];

  /// Known solution of the most recent successful [generate] call
  /// (color -> cells from endpoint A to endpoint B).
  Map<ColorId, List<GridPosition>>? lastSolution;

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
  }) {
    final colors = min(colorCount, _palette.length);
    final cells = rows * columns;
    if (cells - blockCount < colors * 3) return null;

    _Candidate? best;
    var found = 0;
    for (
      var attempt = 0;
      attempt < maxAttempts && found < candidates;
      attempt++
    ) {
      final rng = Random(seed + attempt * 7919);
      final path = _randomHamiltonian(rows, columns, rng);
      var segments = _cut(path, rows, columns, colors, blockCount, rng);
      if (segments == null) continue;

      final blocks = <GridPosition>[];
      if (blockCount > 0) {
        segments = _placeBlocks(segments, blocks, blockCount, colors, rng);
        if (segments == null) continue;
      }
      if (segments.length != colors) continue;
      if (!segments.every(_isGoodSegment)) continue;

      final score = _score(segments, rows, columns);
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
    Random rng,
  ) {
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
  bool _splitLongest(List<List<GridPosition>> segments, Random rng) {
    final order = List<int>.generate(segments.length, (i) => i)
      ..sort((a, b) => segments[b].length.compareTo(segments[a].length));
    for (final idx in order) {
      final seg = segments[idx];
      if (seg.length < 6) return false;
      final cuts = [for (var k = 3; k <= seg.length - 3; k++) k]..shuffle(rng);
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
    Random rng,
  ) {
    final segs = segments.map((s) => List<GridPosition>.from(s)).toList();
    var guard = 0;
    while (blocks.length < count && guard++ < count * 20) {
      final i = rng.nextInt(segs.length);
      final seg = segs[i];
      if (seg.length <= 4) continue;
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
    if (blocks.length < count) return null;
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
    for (var i = 0; i < seg.length; i++) {
      final p = seg[i];
      for (var j = i + 2; j < seg.length; j++) {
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
  double _score(List<List<GridPosition>> segs, int rows, int cols) {
    var score = 0.0;
    final boxes = <(int, int, int, int)>[];
    for (final s in segs) {
      final t = _turns(s);
      score += min(t, 6) * 1.0;
      if (s.length <= 3) score -= 3;
      if (t == 1) score -= 1.5;
      final a = s.first, b = s.last;
      final manhattan = (a.row - b.row).abs() + (a.column - b.column).abs();
      // Path much longer than the direct distance = it detours around others.
      score += min(3.0, (s.length - 1 - manhattan) / 2);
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
