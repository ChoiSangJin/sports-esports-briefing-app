import 'compact_table.dart';
import 'record_sections.dart';
import '../../../models/match_detail.dart';
import 'team_statistics_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../services/report_text.dart';
import '../../../models/unified_match_model.dart';
import '../../../services/ai_summary_service.dart';
import '../../../services/providers.dart';
import '../../../theme/tactical_dark_theme.dart';
import '../../settings/api_key_sheet.dart';
import 'match_card.dart';
import 'source_link.dart';

Future<void> showMatchDetail(BuildContext context, UnifiedMatchModel match) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: const Text('경기 상세'),
            actions: [
              IconButton(
                tooltip: '경기 정보 복사',
                icon: const Icon(Icons.copy_outlined),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(
                      text: [
                        match.title,
                        match.status,
                        for (final team in match.participants)
                          '${team.name} ${team.score ?? ''}'.trim(),
                        if (match.sourceUrl != null) match.sourceUrl!,
                      ].join('\n'),
                    ),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('경기 정보를 복사했습니다.')),
                    );
                  }
                },
              ),
            ],
          ),
          body: SafeArea(child: MatchDetailSheet(match: match)),
        ),
      ),
    );

class MatchDetailSheet extends ConsumerStatefulWidget {
  const MatchDetailSheet({super.key, required this.match});
  final UnifiedMatchModel match;
  @override
  ConsumerState<MatchDetailSheet> createState() => _MatchDetailSheetState();
}

class _MatchDetailSheetState extends ConsumerState<MatchDetailSheet> {
  String _report = '';
  MatchDetail _detail = const MatchDetail();
  String? _summary, _error, _detailError;
  String? _partialSummary;
  Duration? _detailElapsed, _summaryElapsed, _firstTextElapsed;
  bool _loading = true, _busy = false;
  int _section = 0;
  @override
  void initState() {
    super.initState();
    _summary = ref.read(aiProvider).cached(widget.match);
    _load();
  }

  Future<void> _load() async {
    final watch = Stopwatch()..start();
    setState(() {
      _loading = true;
      _detailError = null;
    });
    try {
      final detail = await ref.read(repositoryProvider).details(widget.match);
      if (mounted) {
        setState(() {
          _detail = detail;
          _report = readableReport(detail.asText);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _detailError = '상세 리포트를 가져오지 못했습니다. 스코어만으로 요약할 수 있습니다.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _detailElapsed = watch.elapsed;
          _loading = false;
        });
      }
    }
  }

  Future<void> _summarize({bool refresh = false}) async {
    setState(() {
      _busy = true;
      _error = null;
      _summaryElapsed = null;
      _firstTextElapsed = null;
      _partialSummary = null;
    });
    Stopwatch? watch;
    try {
      final key = await ref.read(keyStorageProvider).read();
      if (key == null ||
          key.isEmpty ||
          !AiModel.validId(ref.read(aiProvider).model)) {
        if (!mounted) return;
        setState(() => _busy = false);
        await showApiKeySheet(context);
        if (!mounted) return;
        final saved = await ref.read(keyStorageProvider).read();
        if (saved == null || saved.isEmpty) return;
        if (!mounted) return;
        setState(() => _busy = true);
      }
      final timer = watch = Stopwatch()..start();
      final result = await ref
          .read(aiProvider)
          .summarize(
            widget.match,
            _report,
            refresh: refresh,
            onProgress: (text) {
              if (!mounted) return;
              setState(() {
                _firstTextElapsed ??= timer.elapsed;
                _partialSummary = text;
              });
            },
          );
      if (mounted) setState(() => _summary = result);
    } on AiFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '요약 또는 기기 저장소에 접근할 수 없습니다.');
    } finally {
      if (mounted) {
        setState(() {
          _summaryElapsed = watch?.elapsed;
          _partialSummary = null;
          _busy = false;
        });
      }
    }
  }

  String _seconds(Duration duration) =>
      '${(duration.inMilliseconds / 1000).toStringAsFixed(1)}초';

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
    children: [
      Text(widget.match.title, style: Theme.of(context).textTheme.titleLarge),
      Wrap(
        spacing: 8,
        children: [
          for (final team in widget.match.participants)
            FilterChip(
              avatar: const Icon(Icons.star_outline),
              label: Text(team.name),
              selected: ref
                  .watch(favoriteTeamsProvider)
                  .contains(FavoriteTeams.key(widget.match.league, team.name)),
              onSelected: (_) => ref
                  .read(favoriteTeamsProvider.notifier)
                  .toggle(FavoriteTeams.key(widget.match.league, team.name)),
            ),
        ],
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final (index, label) in ['요약', '기록·통계', '관련 자료'].indexed)
            ChoiceChip(
              label: Text(label),
              selected: _section == index,
              onSelected: (_) => setState(() => _section = index),
            ),
        ],
      ),
      if (_section == 0) ...[
        if (widget.match.state == MatchState.scheduled) ...[
          const SizedBox(height: 12),
          const Text('경기 전 정보', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text(
            '아직 시작하지 않은 경기입니다. 결과·득점·경기 리포트는 경기 진행 또는 종료 후 제공됩니다. 아래 최근 경기 기록과 관련 자료를 확인하세요.',
          ),
        ],
        const SizedBox(height: 16),
        MatchCard(match: widget.match),
        if (widget.match.sourceUrl != null)
          MatchSourceLink(
            label: '${widget.match.source}에서 확인',
            url: widget.match.sourceUrl!,
          ),
        for (final line in widget.match.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(line, style: scoreStyle.copyWith(fontSize: 14)),
          ),
        if (widget.match.standings.isNotEmpty)
          CompactTable(
            headers: const ['순위', '드라이버 / 팀', '시간 / 상태', '포인트'],
            rows: [
              for (final row in widget.match.standings)
                [
                  row.position,
                  '${row.driver}\n${row.team}',
                  row.time,
                  row.points,
                ],
            ],
          ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0x338B5CF6), Color(0x333B82F6)],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: TacticalColors.violet),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '✦ AI 한국어 요약 & 분석',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 10),
              if (_detailElapsed != null ||
                  _summaryElapsed != null ||
                  _firstTextElapsed != null)
                Text(
                  [
                    if (_detailElapsed case final elapsed?)
                      '경기 상세 ${_detailError == null ? '조회' : '조회 실패'} ${_seconds(elapsed)}',
                    if (_firstTextElapsed case final elapsed?)
                      '첫 텍스트 ${_seconds(elapsed)}',
                    if (_summaryElapsed case final elapsed?)
                      'AI 요약 ${_error == null ? '처리' : '실패까지'} ${_seconds(elapsed)}',
                  ].join(' · '),
                ),
              if (_partialSummary case final text?)
                Text(text)
              else if (_summary != null) ...[
                SelectableText(_summary!),
                const SizedBox(height: 8),
                const Text(
                  '기기에 저장된 AI 요약 · 사실 확인이 필요합니다.',
                  style: TextStyle(
                    fontSize: 11,
                    color: TacticalColors.secondary,
                  ),
                ),
              ],
              if (widget.match.isExample)
                const Text('실제 경기 데이터가 아닌 예시입니다. AI 요약은 비활성화됩니다.')
              else
                FilledButton.icon(
                  onPressed: _busy || _loading
                      ? null
                      : () => _summarize(refresh: _summary != null),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome),
                  label: Text(
                    _busy
                        ? (_partialSummary == null
                              ? '첫 응답 기다리는 중…'
                              : '분석 이어 쓰는 중…')
                        : _summary != null
                        ? '다시 요약 (API 호출)'
                        : 'Gemini AI로 한국어 3줄 요약 & 분석 보기',
                  ),
                ),
              if (_error != null)
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              const Text(
                '요청 시 경기 자료가 Google로 전송됩니다.',
                style: TextStyle(fontSize: 11, color: TacticalColors.secondary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
      if (_section == 1 && _loading) const LinearProgressIndicator(),
      if (_section == 1 && _detailError != null)
        TextButton(onPressed: _load, child: const Text('기록 다시 시도')),
      if (_section == 1 &&
          !_loading &&
          _detailError == null &&
          _detail.teams.isNotEmpty &&
          _detail.statKeys.isNotEmpty) ...[
        const SizedBox(height: 24),
        TeamStatisticsTable(detail: _detail),
      ],
      const SizedBox(height: 24),
      if (_section == 1 && !_loading) ...[
        for (final notice in _detail.notices)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(notice),
          ),
        RecordSections(sections: _detail.sections),
      ],
      if (_section == 0) ...[
        const Text(
          '리포트 · 공식 기록',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (_loading)
          const LinearProgressIndicator()
        else if (_detailError != null) ...[
          Text(_detailError!),
          TextButton(onPressed: _load, child: const Text('리포트 다시 시도')),
        ] else
          SelectableText(
            _detail.article.isEmpty
                ? widget.match.state == MatchState.scheduled
                      ? '경기 전에는 결과 리포트가 없습니다. 제공된 최근 경기와 관련 자료를 확인하세요.'
                      : '현재 연결된 제공처에서 기사 본문을 가져오지 않았습니다. 표시된 기록·영상·기사 검색 또는 공식 출처를 확인하세요.'
                : _detail.article,
          ),
      ],
      if (_section == 1 && _detail.plays.isNotEmpty) ...[
        const SizedBox(height: 20),
        const Text(
          '주요 경기 기록 · 제공처 기록',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        for (final play in _detail.plays)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('• $play'),
          ),
      ],
      if (_section == 2 && _loading) const LinearProgressIndicator(),
      if (_section == 2 && !_loading && _detail.news.isEmpty)
        const Text('제공된 관련 기사가 없습니다.'),
      if (_section == 2 && _detail.news.isNotEmpty) ...[
        const SizedBox(height: 20),
        const Text(
          '관련 기사 · 공식 자료',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const Text('제공처의 관련 자료이며 이 경기만의 리포트가 아닐 수 있습니다.'),
        for (final article in _detail.news)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MatchSourceLink(label: article.title, url: article.url),
              if (article.description.isNotEmpty) Text(article.description),
            ],
          ),
      ],
    ],
  );
}
