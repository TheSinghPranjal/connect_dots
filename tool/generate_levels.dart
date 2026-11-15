import 'dart:convert';
import 'dart:io';

import 'package:connect_dots/features/gameplay/data/campaign_level_factory.dart';
import 'package:connect_dots/features/gameplay/domain/models/color_id.dart';
import 'package:connect_dots/features/gameplay/domain/models/grid_position.dart';
import 'package:connect_dots/features/gameplay/domain/models/level_definition.dart';
import 'package:connect_dots/features/gameplay/domain/solver/level_solver.dart';

/// Exports the campaign to assets/levels/campaign.json (the app loads levels
/// 201+ from it) and proves every level solvable: the generator's known
/// solution is checked to connect each pair and fill every open cell once.
/// Small boards are additionally re-solved from scratch.
///
/// Run with: dart run tool/generate_levels.dart
void main() {
  final factory = CampaignLevelFactory();
  final solver = LevelSolver();
  final levels = <LevelDefinition>[];
  var failures = 0;

  for (var n = 1; n <= CampaignLevelFactory.levelCount; n++) {
    final level = factory.buildLevel(n);
    levels.add(level);
    final problem = verifySolution(level, factory.solutionFor(n));
    var note = problem == null ? '  ok' : '  INVALID: $problem';
    if (problem != null) failures++;
    if (level.rows * level.columns <= 49) {
      final result = solver.solve(level, maxNodes: 500000);
      note += result.solved ? ' solved' : ' SOLVER: ${result.message}';
    }
    stdout.writeln(
      'level ${level.levelNumber}  ${level.rows}x${level.columns}  '
      'colors=${level.colorCount}  blocked=${level.blockedCells.length}$note',
    );
  }

  if (failures > 0) {
    stderr.writeln('\n$failures level(s) failed verification; not writing.');
    exitCode = 1;
    return;
  }

  // Compact: levels 201+ are loaded from this file at runtime.
  final out = jsonEncode({'levels': levels.map((l) => l.toJson()).toList()});
  Directory('assets/levels').createSync(recursive: true);
  File('assets/levels/campaign.json').writeAsStringSync(out);
  stdout.writeln(
    '\nWrote ${levels.length} levels to assets/levels/campaign.json',
  );
}

/// Returns null when [solution] is a valid full-board solution of [level].
String? verifySolution(
  LevelDefinition level,
  Map<ColorId, List<GridPosition>> solution,
) {
  final blocked = level.blockedCells.toSet();
  final used = <GridPosition>{};
  if (solution.length != level.colorCount) return 'color count mismatch';
  for (final color in level.colors) {
    final path = solution[color];
    if (path == null) return '$color missing';
    final ends = level.endpointsForColor(color).map((e) => e.position).toSet();
    if (!ends.containsAll({path.first, path.last})) return '$color ends';
    for (var i = 0; i < path.length; i++) {
      final p = path[i];
      if (!p.isInside(level.rows, level.columns) || blocked.contains(p)) {
        return '$color leaves board at $p';
      }
      if (!used.add(p)) return '$color overlaps at $p';
      if (i > 0) {
        final q = path[i - 1];
        if ((p.row - q.row).abs() + (p.column - q.column).abs() != 1) {
          return '$color jumps at $p';
        }
      }
    }
  }
  final open = level.rows * level.columns - blocked.length;
  if (used.length != open) return 'fills ${used.length}/$open cells';
  return null;
}
