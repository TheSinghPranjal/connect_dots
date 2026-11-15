import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../../../core/constants/game_constants.dart';
import '../domain/models/level_definition.dart';
import 'campaign_level_factory.dart';

abstract class LevelRepository {
  Future<List<LevelDefinition>> getAllLevels();
  Future<LevelDefinition> getLevel(int levelNumber);
  int get levelCount;
}

class LocalLevelRepository implements LevelRepository {
  LocalLevelRepository({CampaignLevelFactory? factory})
    : _factory = factory ?? CampaignLevelFactory();

  /// Levels above this are big carved boards that take seconds to generate,
  /// so they ship pre-built in [campaignAsset] (written by
  /// `dart run tool/generate_levels.dart`). The generator is the fallback.
  static const int prebuiltFrom = 201;
  static const String campaignAsset = 'assets/levels/campaign.json';

  final CampaignLevelFactory _factory;
  List<LevelDefinition>? _levels;
  Future<Map<int, LevelDefinition>>? _prebuilt;

  Future<Map<int, LevelDefinition>> _loadPrebuilt() async {
    try {
      final raw = await rootBundle.loadString(campaignAsset);
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final l in json['levels'] as List<dynamic>)
          if ((l as Map<String, dynamic>)['level'] as int >= prebuiltFrom)
            l['level'] as int: LevelDefinition.fromJson(l),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<LevelDefinition> _build(int levelNumber) async {
    if (levelNumber >= prebuiltFrom) {
      final prebuilt = await (_prebuilt ??= _loadPrebuilt());
      final level = prebuilt[levelNumber];
      if (level != null) return level;
    }
    return _factory.buildLevel(levelNumber);
  }

  @override
  int get levelCount => GameConstants.totalCampaignLevels;

  @override
  Future<List<LevelDefinition>> getAllLevels() async {
    return _levels ??= List.unmodifiable([
      for (var n = 1; n <= levelCount; n++) await _build(n),
    ]);
  }

  @override
  Future<LevelDefinition> getLevel(int levelNumber) async {
    if (levelNumber < 1 || levelNumber > levelCount) {
      throw StateError('Level $levelNumber not found');
    }
    // Built on demand (and cached) — generating all levels up front is slow.
    final level = _levels?[levelNumber - 1] ?? await _build(levelNumber);
    if (levelNumber == 1) {
      return LevelDefinition(
        levelNumber: level.levelNumber,
        rows: level.rows,
        columns: level.columns,
        endpoints: level.endpoints,
        blockedCells: level.blockedCells,
        specialTiles: level.specialTiles,
        difficulty: level.difficulty,
        targetMoves: level.targetMoves,
        timeLimitSeconds: level.timeLimitSeconds,
        moveLimit: level.moveLimit,
        objective: level.objective,
        requiredBonusNodes: level.requiredBonusNodes,
        tutorialData: const {'showHand': true},
      );
    }
    return level;
  }
}
