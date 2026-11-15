import '../../../core/constants/game_constants.dart';
import '../domain/models/cell_type.dart';
import '../domain/models/color_id.dart';
import '../domain/models/grid_position.dart';
import '../domain/models/level_definition.dart';
import '../domain/solver/level_generator.dart';

/// Builds every campaign level deterministically from fixed seeds.
///
/// All levels come from [LevelGenerator], which produces winding,
/// interleaved paths (no straight-line connections). Difficulty ramps through
/// board size, color count, blocked tiles, and how many candidates the
/// generator scores — more candidates means a twistier pick.
class CampaignLevelFactory {
  CampaignLevelFactory({LevelGenerator? generator})
    : _generator = generator ?? LevelGenerator();

  static const int levelCount = GameConstants.totalCampaignLevels;

  final LevelGenerator _generator;
  final Map<int, LevelDefinition> _cache = {};
  final Map<int, Map<ColorId, List<GridPosition>>> _solutions = {};
  List<LevelDefinition>? _all;

  List<LevelDefinition> buildAll() {
    return _all ??= List.unmodifiable([
      for (var n = 1; n <= levelCount; n++) buildLevel(n),
    ]);
  }

  LevelDefinition buildLevel(int n) {
    final cached = _cache[n];
    if (cached != null) return cached;

    final spec = specFor(n);
    LevelDefinition? level;
    // Relax gradually if a seed is unlucky: first drop blocks, then a color.
    // (Levels 1–200 keep their original retry order so they never change.)
    final attempts = spec.wallHoles == 0
        ? [
            (spec.colors, spec.blocks, 0, 0),
            (spec.colors, spec.blocks, 0, 1),
            (spec.colors, 0, 0, 2),
            (spec.colors - 1, 0, 0, 3),
          ]
        : [
            for (var r = 0; r < 4; r++)
              (spec.colors, spec.blocks, spec.wallHoles, r),
            (spec.colors, 0, spec.wallHoles, 4),
            (spec.colors, 0, spec.wallHoles, 5),
            (spec.colors - 1, 0, spec.wallHoles, 6),
            (spec.colors - 1, 0, spec.wallHoles ~/ 2, 7),
          ];
    for (final (colors, blocks, holes, retry) in attempts) {
      level = _generator.generate(
        levelNumber: n,
        rows: spec.size,
        columns: spec.size,
        colorCount: colors,
        difficulty: spec.difficulty,
        seed: 42000 + n * 977 + retry * 131,
        blockCount: blocks,
        targetMoves: spec.targetMovesFor(colors),
        moveLimit: spec.moveLimit,
        timeLimitSeconds: spec.timeLimit,
        objective: spec.objective,
        requiredBonusNodes: spec.bonusNodes,
        candidates: spec.candidates,
        wallHoles: holes,
        minPathLength: spec.minPathLength,
        turnCap: spec.turnCap,
        maxAttempts: spec.wallHoles == 0 ? 400 : 1200,
      );
      if (level != null) break;
    }

    if (level == null) {
      throw StateError('Failed to build deterministic level $n');
    }
    _solutions[n] = _generator.lastSolution!;
    return _cache[n] = level;
  }

  /// The generator's known solution for level [n] (color -> cells from
  /// endpoint A to endpoint B). Used to prove every level is solvable.
  Map<ColorId, List<GridPosition>> solutionFor(int n) {
    buildLevel(n);
    return _solutions[n]!;
  }

  /// Progression for all campaign levels. Sections of 10 match the level
  /// selection screen.
  LevelSpec specFor(int n) {
    // 1–10 Tutorial: small boards, but every path already bends.
    if (n <= 2) {
      return const LevelSpec(
        size: 4,
        colors: 2,
        difficulty: Difficulty.tutorial,
        candidates: 2,
      );
    }
    if (n <= 5) {
      return const LevelSpec(
        size: 5,
        colors: 3,
        difficulty: Difficulty.tutorial,
        candidates: 3,
      );
    }
    if (n <= 10) {
      return const LevelSpec(
        size: 5,
        colors: 4,
        difficulty: Difficulty.easy,
        candidates: 4,
      );
    }
    // 11–30: 6x6, 5 → 6 colors.
    if (n <= 20) {
      return LevelSpec(
        size: 6,
        colors: n <= 15 ? 5 : 6,
        difficulty: Difficulty.easy,
        candidates: 6,
      );
    }
    if (n <= 30) {
      return const LevelSpec(
        size: 6,
        colors: 6,
        difficulty: Difficulty.medium,
        candidates: 10,
      );
    }
    // 31–50: 7x7.
    if (n <= 40) {
      return LevelSpec(
        size: 7,
        colors: n <= 35 ? 6 : 7,
        difficulty: Difficulty.medium,
        candidates: 12,
      );
    }
    if (n <= 50) {
      return const LevelSpec(
        size: 7,
        colors: 7,
        difficulty: Difficulty.hard,
        candidates: 16,
      );
    }
    // 51–60: 7x7 with blocked tiles.
    if (n <= 60) {
      return LevelSpec(
        size: 7,
        colors: 7,
        difficulty: Difficulty.hard,
        candidates: 16,
        blocks: 2 + (n - 51) ~/ 4,
      );
    }
    // 61–80: 8x8.
    if (n <= 70) {
      final bonus = n % 3 == 0 ? 2 : 0;
      return LevelSpec(
        size: 8,
        colors: 8,
        difficulty: Difficulty.hard,
        candidates: 18,
        blocks: n.isOdd ? 2 : 0,
        bonusNodes: bonus,
        objective: bonus > 0
            ? LevelObjectiveType.bonusCollection
            : LevelObjectiveType.normal,
      );
    }
    if (n <= 80) {
      return LevelSpec(
        size: 8,
        colors: n <= 75 ? 8 : 9,
        difficulty: Difficulty.expert,
        candidates: 20,
        blocks: 2 + n % 3,
        bonusNodes: n.isEven ? 2 : 0,
      );
    }
    // 81–100: 8x8 expert, efficiency, then move-limited challenges.
    if (n <= 90) {
      return LevelSpec(
        size: 8,
        colors: 9,
        difficulty: Difficulty.expert,
        candidates: 22,
        blocks: 3 + n % 2,
        bonusNodes: 1,
        objective: LevelObjectiveType.efficiency,
      );
    }
    if (n <= 100) {
      return LevelSpec(
        size: 8,
        colors: 9,
        difficulty: Difficulty.expert,
        candidates: 24,
        blocks: 3 + n % 3,
        moveLimit: 9 + 6 - (n - 91) ~/ 3,
        timeLimit: n >= 98 ? 180 : null,
        objective: LevelObjectiveType.efficiency,
      );
    }
    // 101–150: 9x9.
    if (n <= 110) {
      return const LevelSpec(
        size: 9,
        colors: 9,
        difficulty: Difficulty.expert,
        candidates: 20,
      );
    }
    if (n <= 125) {
      return LevelSpec(
        size: 9,
        colors: n <= 118 ? 9 : 10,
        difficulty: Difficulty.expert,
        candidates: 22,
        blocks: n.isOdd ? 3 : 0,
      );
    }
    if (n <= 140) {
      final bonus = n % 4 == 0 ? 3 : 0;
      return LevelSpec(
        size: 9,
        colors: 10,
        difficulty: Difficulty.expert,
        candidates: 24,
        blocks: 2 + n % 4,
        bonusNodes: bonus,
        objective: bonus > 0
            ? LevelObjectiveType.bonusCollection
            : LevelObjectiveType.normal,
      );
    }
    if (n <= 150) {
      return LevelSpec(
        size: 9,
        colors: 10,
        difficulty: Difficulty.expert,
        candidates: 26,
        blocks: 4 + n % 3,
        bonusNodes: 1,
        moveLimit: n > 145 ? 16 : null,
        objective: LevelObjectiveType.efficiency,
      );
    }
    // 151–200: 10x10.
    if (n <= 165) {
      return LevelSpec(
        size: 10,
        colors: 11,
        difficulty: Difficulty.expert,
        candidates: 24,
        blocks: n.isEven ? 3 : 0,
      );
    }
    if (n <= 180) {
      final bonus = n % 3 == 0 ? 3 : 0;
      return LevelSpec(
        size: 10,
        colors: 11,
        difficulty: Difficulty.expert,
        candidates: 26,
        blocks: 3 + n % 4,
        bonusNodes: bonus,
        objective: bonus > 0
            ? LevelObjectiveType.bonusCollection
            : LevelObjectiveType.efficiency,
      );
    }
    if (n <= 190) {
      return LevelSpec(
        size: 10,
        colors: 12,
        difficulty: Difficulty.expert,
        candidates: 28,
        blocks: 4 + n % 3,
        moveLimit: 20 - (n - 181) ~/ 3,
        objective: LevelObjectiveType.efficiency,
      );
    }
    if (n <= 200) {
      return LevelSpec(
        size: 10,
        colors: 12,
        difficulty: Difficulty.expert,
        candidates: 32,
        blocks: 5 + n % 3,
        moveLimit: 18 - (n - 191) ~/ 3,
        timeLimit: n >= 196 ? 240 : null,
        objective: LevelObjectiveType.efficiency,
      );
    }
    return _lateGameSpec(n);
  }

  /// Levels 201–500: carved, walled boards with long, winding, interlocking
  /// paths. Every path is at least [LevelSpec.minPathLength] cells, so there
  /// are no short "gimme" connections, and the turn cap rises so the scorer
  /// keeps the twistiest candidate.
  LevelSpec _lateGameSpec(int n) {
    final k = n % 10; // position inside a 10-level section
    // 201–220 Walls: 10x10 boards get their first carved walls.
    if (n <= 220) {
      return LevelSpec(
        size: 10,
        colors: n <= 210 ? 11 : 12,
        difficulty: Difficulty.expert,
        candidates: 30,
        wallHoles: 2 + k % 3,
        blocks: k.isOdd ? 2 : 0,
        minPathLength: 5,
        turnCap: 8,
      );
    }
    // 221–260 Maze: 12x12 with walls, 12 → 14 colors.
    if (n <= 260) {
      return LevelSpec(
        size: 12,
        colors: 12 + (n - 221) ~/ 15,
        difficulty: Difficulty.expert,
        candidates: 30,
        wallHoles: 3 + k % 4,
        blocks: 1 + k % 3,
        minPathLength: 5,
        turnCap: 9,
      );
    }
    // 261–300 Labyrinth: denser walls, bonus nodes, then move limits.
    if (n <= 300) {
      final bonus = n <= 280 && n % 3 == 0 ? 3 : 0;
      final limited = n > 290;
      return LevelSpec(
        size: 12,
        colors: 13,
        difficulty: Difficulty.expert,
        candidates: 34,
        wallHoles: 3 + k % 4,
        blocks: 1 + k % 3,
        minPathLength: 6,
        turnCap: 10,
        bonusNodes: limited ? 0 : bonus,
        moveLimit: limited ? 13 + 4 - (n - 291) ~/ 3 : null,
        objective: limited
            ? LevelObjectiveType.efficiency
            : bonus > 0
            ? LevelObjectiveType.bonusCollection
            : LevelObjectiveType.normal,
      );
    }
    // 301–350 Titan: 14x14 jumbo boards, long paths everywhere.
    if (n <= 350) {
      return LevelSpec(
        size: 14,
        colors: 14,
        difficulty: Difficulty.expert,
        candidates: 36,
        wallHoles: 4 + k % 5,
        blocks: 2 + k % 3,
        minPathLength: 7,
        turnCap: 12,
      );
    }
    // 351–400 Mythic: 15 colors, heavier walls, required bonus nodes.
    if (n <= 400) {
      final bonus = n % 4 == 0 ? 4 : 0;
      return LevelSpec(
        size: 14,
        colors: 15,
        difficulty: Difficulty.expert,
        candidates: 40,
        wallHoles: 5 + k % 4,
        blocks: 3 + k % 3,
        minPathLength: 7,
        turnCap: 12,
        bonusNodes: bonus,
        objective: bonus > 0
            ? LevelObjectiveType.bonusCollection
            : LevelObjectiveType.normal,
      );
    }
    // 401–450 Abyss: 16 colors and a tight move budget.
    if (n <= 450) {
      return LevelSpec(
        size: 14,
        colors: n <= 420 ? 15 : 16,
        difficulty: Difficulty.expert,
        candidates: 40,
        wallHoles: 5 + k % 4,
        blocks: 3 + k % 3,
        minPathLength: n <= 420 ? 7 : 6,
        turnCap: 12,
        bonusNodes: n.isEven ? 1 : 0,
        moveLimit: n.isOdd ? 16 + 4 : null,
        objective: LevelObjectiveType.efficiency,
      );
    }
    // 451–500 Eternal: the hardest boards, move limits, timed finale.
    return LevelSpec(
      size: 14,
      colors: 16,
      difficulty: Difficulty.expert,
      candidates: 48,
      wallHoles: 6 + k % 4,
      blocks: 3 + k % 3,
      minPathLength: 6,
      turnCap: 14,
      moveLimit: 16 + 3 - (n - 451) ~/ 17,
      timeLimit: n > 490 ? 600 : null,
      objective: LevelObjectiveType.efficiency,
    );
  }
}

class LevelSpec {
  const LevelSpec({
    required this.size,
    required this.colors,
    required this.difficulty,
    required this.candidates,
    this.blocks = 0,
    this.moveLimit,
    this.timeLimit,
    this.objective = LevelObjectiveType.normal,
    this.bonusNodes = 0,
    this.wallHoles = 0,
    this.minPathLength = 3,
    this.turnCap = 6,
  });

  final int size;
  final int colors;
  final Difficulty difficulty;
  final int candidates;
  final int blocks;
  final int? moveLimit;
  final int? timeLimit;
  final LevelObjectiveType objective;
  final int bonusNodes;

  /// Number of 2x2 wall blocks carved out of the board (even sizes only).
  final int wallHoles;

  /// Shortest allowed path; rules out trivial short connections.
  final int minPathLength;

  /// How many turns per path the scorer rewards before saturating.
  final int turnCap;

  /// One stroke per color is perfect; early levels get a little slack.
  int targetMovesFor(int colorCount) =>
      difficulty.index <= Difficulty.easy.index ? colorCount + 1 : colorCount;
}
