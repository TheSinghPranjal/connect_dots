import 'dart:convert';
import 'dart:io';

import 'package:connect_dots/features/gameplay/data/campaign_level_factory.dart';
import 'package:connect_dots/features/gameplay/domain/solver/level_solver.dart';

/// Exports the campaign to assets/levels/campaign.json and spot-checks
/// solvability on smaller boards.
///
/// Run with: dart run tool/generate_levels.dart
void main() {
  final factory = CampaignLevelFactory();
  final solver = LevelSolver();
  final levels = factory.buildAll();

  for (final level in levels) {
    var note = '';
    if (level.rows * level.columns <= 49) {
      final result = solver.solve(level, maxNodes: 500000);
      note = result.solved ? '  solved' : '  SOLVER: ${result.message}';
    }
    stdout.writeln(
      'level ${level.levelNumber}  ${level.rows}x${level.columns}  '
      'colors=${level.colorCount}  blocked=${level.blockedCells.length}$note',
    );
  }

  final out = const JsonEncoder.withIndent(
    '  ',
  ).convert({'levels': levels.map((l) => l.toJson()).toList()});
  Directory('assets/levels').createSync(recursive: true);
  File('assets/levels/campaign.json').writeAsStringSync(out);
  stdout.writeln(
    '\nWrote ${levels.length} levels to assets/levels/campaign.json',
  );
}
