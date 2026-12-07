import 'dart:io';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import '../utils/match_datetime_formatter.dart';

class ScorecardPdfService {
  /// Generates a professional multi-page A4 PDF scorecard 100% offline
  static Future<Uint8List> generatePdf(MatchState matchState,
      {String? scorerFooterInfo, DateTime? generatedAt}) async {
    _validateScorecard(matchState);
    final pdf = pw.Document();
    final engine = CricketScoringEngine(matchState);
    final timestamp = MatchDateTimeFormatter.summary(
      matchState,
      generatedAt: generatedAt,
    );
    final timestampLines = MatchDateTimeFormatter.pdfLines(
      matchState,
      timestamp,
    );
    pw.MemoryImage? brandLogo;
    try {
      final data =
          await rootBundle.load('assets/branding/cricket_scorer_mark.png');
      brandLogo = pw.MemoryImage(data.buffer.asUint8List());
    } catch (_) {
      // PDF generation remains available in isolated tests and recovery flows.
    }

    final a = matchState.teamA, b = matchState.teamB;
    Team batting(InningsState i) => i.battingTeamId == a.id ? a : b;
    String member(Team t, int n) => n >= t.players.length
        ? ''
        : matchState.displayNameFor(t.id, t.players[n].id, t.players[n].name);
    void page(String label, List<pw.Widget> contents) {
      pdf.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 32, vertical: 26),
        header: (_) => pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 16),
            padding: const pw.EdgeInsets.only(bottom: 9),
            decoration: const pw.BoxDecoration(
                border:
                    pw.Border(bottom: pw.BorderSide(color: green, width: 1.5))),
            child: pw.Row(children: [
              if (brandLogo != null) pw.Image(brandLogo, width: 34, height: 34),
              pw.SizedBox(width: 6),
              txt('TurfScore', 19, bold: true),
              pw.Spacer(),
              txt(label, 10, color: green, bold: true),
            ])),
        footer: (c) => pw.Container(
            margin: const pw.EdgeInsets.only(top: 12),
            padding: const pw.EdgeInsets.only(top: 8),
            decoration: const pw.BoxDecoration(
                border: pw.Border(top: pw.BorderSide(color: line))),
            child: pw.Row(children: [
              pw.Expanded(
                  child: txt(
                      [
                        if (scorerFooterInfo?.isNotEmpty == true)
                          scorerFooterInfo!,
                        'Generated ${MatchDateTimeFormatter.date(timestamp.generatedDateTime)} at ${MatchDateTimeFormatter.time(timestamp.generatedDateTime)}',
                      ].join('   |   '),
                      8,
                      color: muted)),
              txt('${c.pageNumber} / ${c.pagesCount}', 9, bold: true)
            ])),
        build: (_) => contents,
      ));
    }

    final result = matchState.manualResultText ??
        matchState.result?.resultString ??
        (matchState.endedManually
            ? 'Match ended manually'
            : matchState.status.name.toUpperCase());
    page('MATCH SUMMARY', [
      txt('${a.name} vs ${b.name}', 22, bold: true),
      pw.SizedBox(height: 6),
      txt(
          [
            matchState.config.totalOvers == 1
                ? '1 over'
                : '${matchState.config.totalOvers} overs',
            ...timestampLines
          ].join('    |    '),
          10,
          color: muted),
      pw.SizedBox(height: 14),
      pw.Container(
          color: ink,
          padding: const pw.EdgeInsets.all(14),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                for (final i in matchState.innings)
                  pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(vertical: 4),
                      child: pw.Row(children: [
                        pw.Expanded(
                            child: txt(batting(i).name, 15,
                                bold: true, color: PdfColors.white)),
                        txt('${i.totalRuns}/${i.totalWickets}', 19,
                            bold: true, color: PdfColors.white),
                        pw.SizedBox(
                            width: 88,
                            child: pw.Align(
                                alignment: pw.Alignment.centerRight,
                                child: txt('${i.oversFormatted} overs', 11,
                                    color: PdfColors.white))),
                      ])),
              ])),
      strip(result),
      pw.SizedBox(height: 10),
      txt(_formatPdfTossSummary(matchState), 10),
      if (matchState.endedManually)
        txt('Reason: ${matchState.endReasonText ?? "Not specified"}', 10),
      if (matchState.endNote?.isNotEmpty == true)
        txt('Note: ${matchState.endNote}', 10),
      if (matchState.awards.isNotEmpty) ...[
        heading('Match awards'),
        grid(
            ['Award', 'Player', 'Performance'],
            [23, 36, 41],
            3,
            [
              for (final award in matchState.awards)
                [
                  (award.type == MatchAwardType.bestBatter
                          ? 'Best batter'
                          : 'Best bowler') +
                      (award.isManualOverride ? ' (manual)' : ''),
                  '${matchState.displayNameFor(award.teamId, award.playerId, award.playerNameSnapshot)}  (${award.teamNameSnapshot})',
                  [
                    award.summary.replaceAllMapped(
                        RegExp(r'\b1 (balls|wickets|runs)\b'),
                        (m) => m[0]!.substring(0, m[0]!.length - 1)),
                    if (award.secondarySummary.isNotEmpty)
                      award.secondarySummary
                  ].join(' / ')
                ]
            ]),
      ],
      heading('Playing squads'),
      grid(
          ['#', a.name, b.name],
          [8, 46, 46],
          3,
          [
            for (int n = 0; n < a.players.length || n < b.players.length; n++)
              ['${n + 1}', member(a, n), member(b, n)]
          ]),
      pw.SizedBox(height: 6),
      txt('C = Captain     WK = Wicketkeeper', 9, color: muted),
      pw.SizedBox(height: 10),
      txt('Match ID: ${matchState.matchId}', 8, color: muted),
      if ([...matchState.teamA.players, ...matchState.teamB.players]
          .any((player) => player.isLateAddition)) ...[
        pw.SizedBox(height: 24),
        pw.Text(
          'Late additions',
          style: pw.TextStyle(
            fontSize: 16,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.green800,
          ),
        ),
        pw.SizedBox(height: 8),
        ...[matchState.teamA, matchState.teamB].expand(
          (team) => team.players.where((player) => player.isLateAddition).map(
                (player) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 4),
                  child: pw.Text(
                    '${player.name} – ${team.name} – joined during '
                    '${player.joinedInningsId ?? 'the match'}'
                    '${player.joinedOverNumber == null ? '' : ' at ${player.joinedOverNumber!}.${player.joinedDeliverySequence ?? 0} overs'}',
                  ),
                ),
              ),
        ),
      ],
    ]);
    for (final i in matchState.innings) {
      final team = batting(i);
      page(
          'INNINGS  ${i.inningsNumber}',
          _buildInningsPdfSection(
              innings: i,
              team: team,
              bowlingTeam: team.id == a.id ? b : a,
              engine: engine));
    }
    return pdf.save();
  }

  static const ink = PdfColor.fromInt(0xff152d39);
  static const green = PdfColor.fromInt(0xff00634e);
  static const muted = PdfColor.fromInt(0xff49616c);
  static const line = PdfColor.fromInt(0xffdce6e5);
  static const pale = PdfColor.fromInt(0xffe4f3ed);

  static pw.Widget txt(String value, double size,
          {bool bold = false, PdfColor color = ink}) =>
      pw.Text(value,
          style: pw.TextStyle(
              fontSize: size,
              color: color,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal));
  static pw.Widget heading(String value) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 15, bottom: 6),
      child: txt(value, 13, bold: true));
  static pw.Widget strip(String value) => pw.Container(
      width: double.infinity,
      color: pale,
      padding: const pw.EdgeInsets.all(10),
      child: txt(value, 12, color: green, bold: true));
  static pw.Widget grid(
      List<String> headers, List<int> widths, int left, List<List<String>> rows,
      {int highlight = -1}) {
    pw.TableRow row(List<String> data, int index) => pw.TableRow(
            repeat: index < 0,
            decoration: pw.BoxDecoration(
                color: index < 0
                    ? green
                    : index.isEven
                        ? PdfColors.white
                        : const PdfColor.fromInt(0xfff2f6f6)),
            children: [
              for (int j = 0; j < data.length; j++)
                pw.Container(
                    alignment: j < left
                        ? pw.Alignment.centerLeft
                        : pw.Alignment.centerRight,
                    padding: const pw.EdgeInsets.symmetric(
                        horizontal: 5, vertical: 5),
                    child: txt(data[j], index < 0 ? 9 : 10,
                        bold: index < 0 || j == highlight,
                        color: index < 0
                            ? PdfColors.white
                            : j == highlight
                                ? green
                                : ink))
            ]);
    return pw.Table(
        columnWidths: {
          for (int j = 0; j < widths.length; j++)
            j: pw.FlexColumnWidth(widths[j].toDouble())
        },
        defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          row(headers, -1),
          for (int i = 0; i < rows.length; i++) row(rows[i], i)
        ]);
  }

  static List<pw.Widget> _buildInningsPdfSection({
    required InningsState innings,
    required Team team,
    required Team bowlingTeam,
    required CricketScoringEngine engine,
  }) {
    final batters =
        engine.getBatterScorecards(team, inningsId: innings.inningsId);
    final batted = batters.where((batter) => batter.hasBatted).toList();
    final didNotBat = batters.where((batter) => !batter.hasBatted).toList();
    final bowlers = engine.getBowlerScorecards(
      bowlingTeam,
      inningsId: innings.inningsId,
    );
    final events = engine.state.events
        .where((event) => event.inningsId == innings.inningsId)
        .toList();
    final wideRuns = events.fold<int>(0, (sum, event) => sum + event.wideRuns);
    final noBallRuns =
        events.fold<int>(0, (sum, event) => sum + event.noBallRuns);
    final byeRuns = events.fold<int>(0, (sum, event) => sum + event.byeRuns);
    final legByeRuns =
        events.fold<int>(0, (sum, event) => sum + event.legByeRuns);
    final penaltyRuns =
        events.fold<int>(0, (sum, event) => sum + event.penaltyRuns);
    String displayName(String playerId, String playerName, String teamId) =>
        engine.state.displayNameFor(teamId, playerId, playerName);
    final overNumbers = events.map((event) => event.overNumber).toSet().toList()
      ..sort();
    var legal = 0;
    final perOver = engine.state.config.ballsPerOver;
    var runningTotal = 0;
    final fallOfWickets = <String>[];
    for (final event in events) {
      runningTotal += event.totalRuns;
      if (event.isLegal) legal++;
      if (event.wicket != null &&
          WicketHandler.countsAsTeamWicket(event.wicket!.type)) {
        final player = team.players.firstWhere(
          (item) => item.id == event.wicket!.dismissedPlayerId,
          orElse: () => Player(
            id: event.wicket!.dismissedPlayerId,
            name: 'Unknown batter',
          ),
        );
        fallOfWickets.add(
          '$runningTotal-${fallOfWickets.length + 1} (${displayName(player.id, player.name, team.id)}, ${legal ~/ perOver}.${legal % perOver} ov)',
        );
      }
    }

    final extras = wideRuns + noBallRuns + byeRuns + legByeRuns + penaltyRuns;
    return [
      txt('${team.name} batting', 20, bold: true),
      pw.SizedBox(height: 8),
      strip(
          '${innings.totalRuns}/${innings.totalWickets}  ${innings.completionReason == "All Out" ? "(all out)" : ""}    |    ${innings.oversFormatted} overs    |    Run rate ${innings.runRate.toStringAsFixed(2)}'),
      pw.SizedBox(height: 8),
      txt('Squad: ${innings.playingMemberCountSnapshot}     Maximum wickets: ${innings.maximumWickets}',
          9,
          color: muted),
      pw.SizedBox(height: 8),
      grid(
          ['Batter', 'Dismissal', 'R', 'B', '4s', '6s', 'SR'],
          [26, 34, 8, 8, 6, 6, 12],
          2,
          [
            for (final b in batted)
              [
                displayName(b.playerId, b.playerName, team.id),
                b.dismissalInfo,
                '${b.runs}',
                '${b.ballsFaced}',
                '${b.fours}',
                '${b.sixes}',
                b.strikeRate.toStringAsFixed(1)
              ]
          ],
          highlight: 2),
      pw.SizedBox(height: 7),
      txt('Extras  $extras     Wides $wideRuns    No-balls $noBallRuns    Byes $byeRuns    Leg byes $legByeRuns    Penalty $penaltyRuns',
          10,
          bold: true),
      if (didNotBat.isNotEmpty) ...[
        pw.SizedBox(height: 6),
        txt('Did not bat: ${didNotBat.map((b) => displayName(b.playerId, b.playerName, team.id)).join(", ")}',
            10,
            color: muted),
      ],
      heading('${bowlingTeam.name} bowling'),
      grid(
          ['Bowler', 'O', 'M', 'R', 'W', 'Wd', 'NB', 'Econ'],
          [34, 10, 8, 9, 8, 9, 9, 13],
          1,
          [
            for (final b in bowlers)
              [
                displayName(b.playerId, b.playerName, bowlingTeam.id),
                b.oversFormatted,
                '${b.maidens}',
                '${b.runsConceded}',
                '${b.wickets}',
                '${b.wides}',
                '${b.noBalls}',
                b.economyRate.toStringAsFixed(2)
              ]
          ],
          highlight: 4),
      heading('Fall of wickets'),
      txt(
          fallOfWickets.isEmpty
              ? 'No wickets fell'
              : fallOfWickets.join('    /    '),
          10),
      if (overNumbers.isNotEmpty) ...[
        heading('Over summary'),
        grid(
            ['Over', 'Deliveries', 'Runs', 'Wickets'],
            [11, 61, 13, 15],
            2,
            [
              for (final number in overNumbers)
                (() {
                  final balls = events.where((e) => e.overNumber == number);
                  return [
                    '${number + 1}',
                    balls.map((e) => e.displayLabel).join('     '),
                    balls.fold<int>(0, (n, e) => n + e.totalRuns).toString(),
                    balls
                        .where((e) =>
                            e.wicket != null &&
                            WicketHandler.countsAsTeamWicket(e.wicket!.type))
                        .length
                        .toString()
                  ];
                })()
            ],
            highlight: 2),
      ]
    ];
  }

  /// Saves PDF to local application documents directory
  static Future<File> savePdfLocally(MatchState matchState) async {
    final pdfBytes = await generatePdf(matchState);
    final dir = await getApplicationDocumentsDirectory();

    final dateStr = DateTime.now().toIso8601String().split('T').first;
    final sanitizedTeamA = matchState.teamA.name
        .replaceAll(RegExp(r'[^\w\s]+'), '')
        .replaceAll(' ', '_');
    final sanitizedTeamB = matchState.teamB.name
        .replaceAll(RegExp(r'[^\w\s]+'), '')
        .replaceAll(' ', '_');

    final fileName =
        '${sanitizedTeamA}_vs_${sanitizedTeamB}_${dateStr}_Scorecard.pdf';
    final file = File('${dir.path}/$fileName');

    await file.writeAsBytes(pdfBytes);
    return file;
  }

  static void _validateScorecard(MatchState state) {
    if (state.status != MatchStatus.completed &&
        state.status != MatchStatus.abandoned &&
        state.status != MatchStatus.noResult &&
        state.status != MatchStatus.cancelled) {
      throw StateError('A PDF can only be generated after a match has ended.');
    }
    if (state.innings.isEmpty ||
        (!state.endedManually && state.events.isEmpty)) {
      throw StateError(
        'The ended match does not contain persisted innings data.',
      );
    }
    for (final innings in state.innings) {
      final events = state.events
          .where((event) => event.inningsId == innings.inningsId)
          .toList();
      final runs = events.fold<int>(0, (sum, event) => sum + event.totalRuns);
      final legalBalls = events.where((event) => event.isLegal).length;
      if (runs != innings.totalRuns || legalBalls != innings.legalBallsBowled) {
        throw StateError(
          'Scorecard validation failed for innings ${innings.inningsNumber}.',
        );
      }
    }
  }

  static String _formatPdfTossSummary(MatchState state) {
    if (state.tossWinnerTeamId.isEmpty || state.tossDecision.isEmpty) {
      return 'Toss details unavailable';
    }
    final winnerName = state.tossWinnerTeamId == state.teamA.id
        ? state.teamA.name
        : (state.tossWinnerTeamId == state.teamB.id
            ? state.teamB.name
            : 'Unknown Team');
    final decisionText = state.tossDecision.toUpperCase() == 'BAT'
        ? 'elected to bat'
        : 'elected to bowl';
    String summary = 'Toss: $winnerName won toss & $decisionText';
    if (state.tossCall != null && state.coinResult != null) {
      summary += ' (Called ${state.tossCall} · Landed ${state.coinResult})';
    }
    return summary;
  }
}
