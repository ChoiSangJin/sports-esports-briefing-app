import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../features/scores/data/score_repository.dart';
import '../models/unified_match_model.dart';
import 'api_key_storage_service.dart';
import 'ai_summary_service.dart';

final preferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError(),
);
final keyStorageProvider = Provider((ref) => ApiKeyStorageService());
final keyPresentProvider = FutureProvider<bool>((ref) async {
  final key = await ref.watch(keyStorageProvider).read();
  return key != null && key.isNotEmpty;
});
final aiProvider = Provider((ref) {
  final service = AiSummaryService(
    ref.watch(preferencesProvider),
    ref.watch(keyStorageProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
final dioProvider = Provider((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  ref.onDispose(() => dio.close());
  return dio;
});
final repositoryProvider = Provider(
  (ref) => ScoreRepository(
    ref.watch(dioProvider),
    preferences: ref.watch(preferencesProvider),
  ),
);
final selectedDateProvider = StateProvider((ref) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
});
final selectedLeagueProvider = StateProvider<League?>((ref) => null);
final myMatchesProvider = StateProvider<bool>((ref) => false);
final favoriteTeamsProvider = StateNotifierProvider<FavoriteTeams, Set<String>>(
  (ref) => FavoriteTeams(ref.watch(preferencesProvider)),
);

class FavoriteTeams extends StateNotifier<Set<String>> {
  FavoriteTeams(this.preferences)
    : super((preferences.getStringList('favorite_teams') ?? []).toSet());
  final SharedPreferences preferences;

  static String key(League league, String team) => '${league.name}:$team';

  Future<void> toggle(String team) async {
    final next = {...state};
    if (!next.remove(team)) next.add(team);
    state = next;
    await preferences.setStringList('favorite_teams', next.toList());
  }
}

final favoritesProvider = StateNotifierProvider<Favorites, Set<League>>(
  (ref) => Favorites(ref.watch(preferencesProvider)),
);

class Favorites extends StateNotifier<Set<League>> {
  Favorites(this.preferences)
    : super({
        for (final league in League.values)
          if ((preferences.getStringList('favorite_leagues') ?? []).contains(
            league.name,
          ))
            league,
      });
  final SharedPreferences preferences;
  Future<void> toggle(League league) async {
    state = state.contains(league)
        ? ({...state}..remove(league))
        : {...state, league};
    await preferences.setStringList(
      'favorite_leagues',
      state.map((e) => e.name).toList(),
    );
  }
}

final leagueScoresProvider = FutureProvider.autoDispose
    .family<LeagueResult, League>((ref, league) {
      final day = ref.watch(selectedDateProvider);
      final now = DateTime.now();
      if (league == League.lol &&
          day.year == now.year &&
          day.month == now.month &&
          day.day == now.day) {
        final timer = Timer.periodic(const Duration(seconds: 30), (_) {
          final view = (day: day, league: ref.read(selectedLeagueProvider));
          if (ref.read(readingScoreboardProvider) != view) ref.invalidateSelf();
        });
        ref.onDispose(timer.cancel);
      }
      return ref.watch(repositoryProvider).loadWithTimestamp(league, day);
    });

// Keep all leagues in the active view observed, and publish one complete list.
// Scrolling must never dispose/reload individual sections or collapse their height.
typedef ScoreboardView = ({DateTime day, League? league});
final scoreboardProvider = FutureProvider.autoDispose
    .family<List<LeagueResult>, ScoreboardView>((ref, view) {
      final leagues = view.league == null ? League.values : [view.league!];
      return Future.wait([
        for (final league in leagues)
          ref.watch(leagueScoresProvider(league).future),
      ]);
    });

// Pause automatic list replacement while the user is reading below the top.
final readingScoreboardProvider = StateProvider<ScoreboardView?>((ref) {
  ref.watch(selectedDateProvider);
  ref.watch(selectedLeagueProvider);
  return null;
});
