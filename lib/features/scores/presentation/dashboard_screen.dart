import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/unified_match_model.dart';
import '../../../services/providers.dart';
import '../../../theme/tactical_dark_theme.dart';
import '../../settings/api_key_sheet.dart';
import 'match_card.dart';
import 'match_detail_sheet.dart';
import 'source_link.dart';
import '../data/korean_league_service.dart';
import '../data/score_repository.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDateProvider);
    final selected = ref.watch(selectedLeagueProvider);
    final favorites = ref.watch(favoritesProvider);
    final favoriteTeams = ref.watch(favoriteTeamsProvider);
    final myMatches = ref.watch(myMatchesProvider);
    final leagues = [...League.values]
      ..sort((a, b) {
        final favored =
            (favorites.contains(b) ? 1 : 0) - (favorites.contains(a) ? 1 : 0);
        return favored != 0 ? favored : a.index.compareTo(b.index);
      });
    final view = (day: day, league: selected);
    final scores = ref.watch(scoreboardProvider(view));
    final keyStatus = ref.watch(keyPresentProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '스포츠 한눈에',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.5,
              ),
            ),
            Text(
              '스포츠 & e스포츠 브리핑',
              style: TextStyle(fontSize: 11, color: TacticalColors.secondary),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '관심 리그 선택',
            icon: const Icon(Icons.star_outline),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => Consumer(
                builder: (context, ref, _) => SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('관심 리그 선택'),
                        const Text('팀은 경기 상세에서 별표로 추가할 수 있습니다.'),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final league in League.values)
                              FilterChip(
                                label: Text(league.label),
                                selected: ref
                                    .watch(favoritesProvider)
                                    .contains(league),
                                onSelected: (_) => ref
                                    .read(favoritesProvider.notifier)
                                    .toggle(league),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'API Key & 설정',
            onPressed: () => showApiKeySheet(context),
            icon: Badge(
              backgroundColor: keyStatus.hasError
                  ? Colors.amber
                  : keyStatus.valueOrNull == true
                  ? Colors.greenAccent
                  : Colors.redAccent,
              smallSize: 8,
              child: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: '이전 날짜',
                  onPressed: () =>
                      ref.read(selectedDateProvider.notifier).state = DateTime(
                        day.year,
                        day.month,
                        day.day - 1,
                      ),
                  icon: const Icon(Icons.chevron_left),
                ),
                TextButton(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: day,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) {
                      ref.read(selectedDateProvider.notifier).state = picked;
                    }
                  },
                  child: Text(
                    '${day.year}.${day.month.toString().padLeft(2, '0')}.${day.day.toString().padLeft(2, '0')}',
                    style: scoreStyle.copyWith(fontSize: 18),
                  ),
                ),
                IconButton(
                  tooltip: '다음 날짜',
                  onPressed: () =>
                      ref.read(selectedDateProvider.notifier).state = DateTime(
                        day.year,
                        day.month,
                        day.day + 1,
                      ),
                  icon: const Icon(Icons.chevron_right),
                ),
                TextButton(
                  onPressed: () {
                    final now = DateTime.now();
                    ref.read(selectedDateProvider.notifier).state = DateTime(
                      now.year,
                      now.month,
                      now.day,
                    );
                  },
                  child: const Text('오늘'),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                '기기 현지 날짜 기준 · 아래로 당겨 새로고침',
                style: TextStyle(color: TacticalColors.secondary, fontSize: 11),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('전체'),
                  selected: !myMatches,
                  onSelected: (_) =>
                      ref.read(myMatchesProvider.notifier).state = false,
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('내 경기'),
                  selected: myMatches,
                  onSelected: (_) =>
                      ref.read(myMatchesProvider.notifier).state = true,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('모든 리그'),
                      selected: selected == null,
                      onSelected: (_) =>
                          ref.read(selectedLeagueProvider.notifier).state =
                              null,
                    ),
                  ),
                  for (final league in leagues)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(league.label),
                        selected: selected == league,
                        selectedColor: TacticalColors.league(
                          league,
                        ).withValues(alpha: 0.15),
                        side: selected == league
                            ? BorderSide(color: TacticalColors.league(league))
                            : null,
                        onSelected: (_) =>
                            ref.read(selectedLeagueProvider.notifier).state =
                                league,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  ref.read(repositoryProvider).clearCache();
                  final targets = selected == null ? leagues : [selected];
                  for (final league in targets) {
                    ref.invalidate(leagueScoresProvider(league));
                  }
                  await Future.wait(
                    targets.map(
                      (league) => ref.read(leagueScoresProvider(league).future),
                    ),
                  );
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification.metrics.axis == Axis.vertical &&
                        notification is ScrollUpdateNotification) {
                      ref.read(readingScoreboardProvider.notifier).state =
                          notification.metrics.pixels > 0 ? view : null;
                    }
                    return false;
                  },
                  child: scores.when(
                    skipLoadingOnReload: true,
                    skipLoadingOnRefresh: true,
                    loading: () => ListView(
                      children: const [
                        Padding(
                          padding: EdgeInsets.all(20),
                          child: LinearProgressIndicator(),
                        ),
                      ],
                    ),
                    error: (_, stack) => ListView(
                      children: [
                        TextButton(
                          onPressed: () =>
                              ref.invalidate(scoreboardProvider(view)),
                          child: const Text('경기 조회 실패 · 다시 시도'),
                        ),
                      ],
                    ),
                    data: (results) {
                      final visible = [
                        for (final result in results)
                          if (!myMatches || favorites.contains(result.league))
                            result
                          else if (result.matches.any(
                            (match) => match.participants.any(
                              (team) => favoriteTeams.contains(
                                FavoriteTeams.key(result.league, team.name),
                              ),
                            ),
                          ))
                            LeagueResult(
                              result.league,
                              result.matches
                                  .where(
                                    (match) => match.participants.any(
                                      (team) => favoriteTeams.contains(
                                        FavoriteTeams.key(
                                          result.league,
                                          team.name,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              result.warning,
                              result.source,
                              result.isUpcoming,
                              result.seasonNotice,
                              result.checkedAt,
                            ),
                      ];
                      return SingleChildScrollView(
                        key: ValueKey(view),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (visible.isEmpty)
                              const Text(
                                '표시할 관심 경기가 없습니다. 상단 별표에서 관심 리그를 추가하세요.',
                              ),
                            for (final league
                                in (selected == null ? leagues : [selected]))
                              if (visible.any((r) => r.league == league))
                                _LeagueSection(
                                  key: ValueKey(league),
                                  league: league,
                                  data: visible.firstWhere(
                                    (r) => r.league == league,
                                  ),
                                ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Text(
                                '공개 제공처 데이터 · 지연 또는 누락될 수 있습니다.\nAI 요약은 Google에 경기 자료를 전송하며 오류가 있을 수 있습니다.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: TacticalColors.secondary,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LeagueSection extends ConsumerWidget {
  const _LeagueSection({super.key, required this.league, required this.data});
  final League league;
  final LeagueResult data;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10, top: 8),
          child: Text(
            league.label,
            style: TextStyle(
              color: TacticalColors.league(league),
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (data.checkedAt case final checked?)
              Text(
                '${data.source.isEmpty ? league.label : data.source} · '
                '${data.warning == null ? '조회' : '조회 실패'} '
                '${TimeOfDay.fromDateTime(checked.toLocal()).format(context)}',
              ),
            if (data.seasonNotice != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    data.seasonNotice!,
                    style: const TextStyle(height: 1.6),
                  ),
                ),
              ),
            if (data.isUpcoming && data.matches.isNotEmpty) ...[
              const Text('선택한 날짜에 제공된 경기가 없습니다.'),
              TextButton(
                onPressed: () {
                  final date = data.matches.first.startsAt.toLocal();
                  ref.read(selectedDateProvider.notifier).state = DateTime(
                    date.year,
                    date.month,
                    date.day,
                  );
                },
                child: Text(
                  '다음 경기 보기 · ${MaterialLocalizations.of(context).formatMediumDate(data.matches.first.startsAt.toLocal())}',
                ),
              ),
            ],
            if (league == League.lol)
              const MatchSourceLink(
                label: 'LoL 공식 일정 · 공개된 일정 범위',
                url: 'https://lolesports.com/ko-KR/schedule',
              ),
            if (league == League.kbo)
              const MatchSourceLink(
                label: 'KBO 공식 게임센터',
                url:
                    'https://www.koreabaseball.com/Schedule/GameCenter/Main.aspx',
              ),
            if (KoreanLeagueService.supports(league))
              MatchSourceLink(
                label: KoreanLeagueService.source(league),
                url: KoreanLeagueService.officialUrl(league),
              ),
            if (data.warning != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.warning!,
                      style: const TextStyle(color: TacticalColors.secondary),
                    ),
                    Wrap(
                      spacing: 12,
                      children: [
                        Consumer(
                          builder: (context, ref, child) => TextButton(
                            onPressed: () =>
                                ref.invalidate(leagueScoresProvider(league)),
                            child: const Text('다시 시도'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            if (data.warning == null &&
                data.seasonNotice == null &&
                data.matches.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text(
                  '이 날짜에 제공된 경기가 없습니다.',
                  style: TextStyle(color: TacticalColors.secondary),
                ),
              ),
            for (final match
                in data.isUpcoming ? const <UnifiedMatchModel>[] : data.matches)
              MatchCard(
                match: match,
                onTap: () => showMatchDetail(context, match),
              ),
          ],
        ),
      ],
    );
  }
}
