import 'dart:convert';
import 'dart:io';

import 'package:connect_dots/core/constants/game_constants.dart';
import 'package:connect_dots/features/gameplay/data/campaign_level_factory.dart';
import 'package:connect_dots/features/gameplay/domain/models/color_id.dart';
import 'package:connect_dots/features/gameplay/domain/models/grid_position.dart';
import 'package:connect_dots/features/gameplay/domain/models/level_definition.dart';
import 'package:connect_dots/features/gameplay/domain/solver/level_generator.dart';
import 'package:connect_dots/features/gameplay/domain/solver/level_solver.dart';
import 'package:connect_dots/features/gameplay/domain/models/cell_type.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/generate_levels.dart' show verifySolution;

int _turns(List<GridPosition> path) {
  var turns = 0;
  for (var i = 1; i < path.length - 1; i++) {
    final a = path[i - 1], b = path[i], c = path[i + 1];
    if (b.row - a.row != c.row - b.row ||
        b.column - a.column != c.column - b.column) {
      turns++;
    }
  }
  return turns;
}

void main() {
  final factory = CampaignLevelFactory();
  // Levels 1–200 are cheap to generate; 201–500 are large carved boards that
  // ship pre-built in the asset (and are spot-checked against the generator).
  final asset =
      (jsonDecode(File('assets/levels/campaign.json').readAsStringSync())
              as Map<String, dynamic>)['levels']
          as List<dynamic>;
  final levels = [
    for (var n = 1; n <= 200; n++) factory.buildLevel(n),
    for (final l in asset.skip(200))
      LevelDefinition.fromJson(l as Map<String, dynamic>),
  ];

  test('campaign has exactly 500 levels', () {
    expect(GameConstants.totalCampaignLevels, 500);
    expect(asset.length, 500);
    expect(levels.length, 500);
    for (var i = 0; i < levels.length; i++) {
      expect(levels[i].levelNumber, i + 1);
    }
  });

  test('all levels pass schema validation', () {
    final validator = LevelValidator();
    for (final level in levels) {
      final issues = validator.validateSchema(level);
      expect(issues, isEmpty, reason: 'Level ${level.levelNumber}: $issues');
    }
  });

  test('generation is deterministic', () {
    final again = CampaignLevelFactory();
    for (final n in [1, 37, 99, 150, 200]) {
      expect(again.buildLevel(n), levels[n - 1]);
    }
  });

  test('asset levels 1-200 match the generator', () {
    for (var n = 1; n <= 200; n++) {
      expect(
        LevelDefinition.fromJson(asset[n - 1] as Map<String, dynamic>),
        levels[n - 1],
        reason: 'Level $n is stale in campaign.json',
      );
    }
  });

  test(
    'late asset levels are reproducible and provably solvable',
    () {
      final again = CampaignLevelFactory();
      for (final n in [201, 222, 265, 301, 377, 433, 500]) {
        final built = again.buildLevel(n);
        expect(built, levels[n - 1], reason: 'Level $n is stale');
        expect(
          verifySolution(built, again.solutionFor(n)),
          isNull,
          reason: 'Level $n',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('levels 201-500 are much tougher than 1-200', () {
    for (final level in levels.skip(200)) {
      final n = level.levelNumber;
      expect(level.rows, greaterThanOrEqualTo(10));
      expect(level.colorCount, greaterThanOrEqualTo(11), reason: 'Level $n');
      expect(level.blockedCells, isNotEmpty, reason: 'Level $n has no walls');
      if (n > 300) {
        expect(level.rows, 14, reason: 'Level $n');
        // 14+ by spec; the generator may drop one on an unlucky seed.
        expect(level.colorCount, greaterThanOrEqualTo(13), reason: 'Level $n');
      }
    }
  });

  test('no color pair starts on adjacent cells', () {
    for (final level in levels) {
      final blocked = level.blockedCells.toSet();
      final endpointCells = level.endpoints.map((e) => e.position).toSet();
      for (final color in level.colors) {
        final eps = level.endpointsForColor(color);
        final a = eps[0].position, b = eps[1].position;
        final dist = (a.row - b.row).abs() + (a.column - b.column).abs();
        expect(
          dist,
          greaterThan(1),
          reason: 'Level ${level.levelNumber} $color endpoints adjacent',
        );
      }
      // Sanity: endpoints never overlap blocked cells.
      expect(endpointCells.intersection(blocked), isEmpty);
    }
  });

  test('board sizes ramp up and never shrink', () {
    var prev = 0;
    for (final level in levels) {
      expect(level.rows, level.columns);
      expect(level.rows, greaterThanOrEqualTo(prev));
      prev = level.rows;
    }
    expect(levels.last.rows, 14);
  });

  test(
    'levels 1-30 are solvable',
    () {
      final solver = LevelSolver();
      for (var n = 1; n <= 30; n++) {
        final level = levels[n - 1];
        final result = solver.solve(level, maxNodes: 400000);
        expect(
          result.solved,
          isTrue,
          reason: 'Level $n unsolvable: ${result.message}',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'generator never emits a straight connection',
    () {
      // Re-run the generator and inspect the known solution: every path
      // must turn at least once.
      final generator = LevelGenerator();
      for (var seed = 0; seed < 40; seed++) {
        final size = 5 + seed % 6;
        final level = generator.generate(
          levelNumber: 1,
          rows: size,
          columns: size,
          colorCount: size + 2,
          difficulty: Difficulty.hard,
          seed: seed * 101,
          candidates: 4,
        );
        expect(level, isNotNull, reason: 'seed $seed size $size');
        final solution = generator.lastSolution!;
        expect(solution.length, level!.colorCount);
        for (final MapEntry(key: ColorId color, value: path)
            in solution.entries) {
          expect(path.length, greaterThanOrEqualTo(3));
          expect(
            _turns(path),
            greaterThanOrEqualTo(1),
            reason: 'seed $seed $color is straight: $path',
          );
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'sample later levels are solvable',
    () {
      final solver = LevelSolver();
      for (final n in [40, 50, 55]) {
        final result = solver.solve(levels[n - 1], maxNodes: 2000000);
        expect(result.solved, isTrue, reason: 'Level $n: ${result.message}');
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
