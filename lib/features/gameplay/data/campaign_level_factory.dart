import '../../../core/constants/game_constants.dart';
import '../domain/models/cell_type.dart';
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
    final attempts = [
      (spec.colors, spec.blocks, 0),
      (spec.colors, spec.blocks, 1),
      (spec.colors, 0, 2),
      (spec.colors - 1, 0, 3),
    ];
    for (final (colors, blocks, retry) in attempts) {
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
      );
      if (level != null) break;
    }

    if (level == null) {
      throw StateError('Failed to build deterministic level $n');
    }
    return _cache[n] = level;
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

  /// One stroke per color is perfect; early levels get a little slack.
  int targetMovesFor(int colorCount) =>
      difficulty.index <= Difficulty.easy.index ? colorCount + 1 : colorCount;
}
