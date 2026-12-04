import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme.dart';
import '../../common/widgets/sports_ui.dart';
import 'turfscore_coin_widget.dart';

/// A toss outcome. Physical tosses have no in-app call or coin result.
class DigitalCoinTossResult {
  final String? tossCallingTeamId;
  final String? tossCall; // 'HEADS' or 'TAILS'
  final String? coinResult; // 'HEADS' or 'TAILS'
  final String tossWinnerTeamId;
  final String tossDecision; // 'BAT' or 'BOWL'

  const DigitalCoinTossResult({
    required this.tossCallingTeamId,
    required this.tossCall,
    required this.coinResult,
    required this.tossWinnerTeamId,
    required this.tossDecision,
  });
}

class DigitalCoinTossWidget extends StatefulWidget {
  final String teamAId;
  final String teamAName;
  final String teamBId;
  final String teamBName;

  final String? initialCallingTeamId;
  final String? initialTossCall;
  final String? initialCoinResult;
  final String? initialTossWinnerId;
  final String? initialTossDecision;

  final ValueChanged<DigitalCoinTossResult>? onTossCompleted;
  final VoidCallback? onTossReset;

  const DigitalCoinTossWidget({
    super.key,
    required this.teamAId,
    required this.teamAName,
    required this.teamBId,
    required this.teamBName,
    this.initialCallingTeamId,
    this.initialTossCall,
    this.initialCoinResult,
    this.initialTossWinnerId,
    this.initialTossDecision,
    this.onTossCompleted,
    this.onTossReset,
  });

  @override
  State<DigitalCoinTossWidget> createState() => _DigitalCoinTossWidgetState();
}

class _DigitalCoinTossWidgetState extends State<DigitalCoinTossWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flip;
  late String? _caller = widget.initialCallingTeamId;
  late String? _call = widget.initialTossCall;
  late String? _coin = widget.initialCoinResult;
  late String? _winner = widget.initialTossWinnerId;
  late String _decision = widget.initialTossDecision ?? 'BAT';
  late bool _manual = _winner != null && _coin == null;
  bool _flipping = false;

  bool get _hasDecision =>
      _winner != null && _decision.isNotEmpty && !_flipping;

  @override
  void initState() {
    super.initState();
    _flip = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void dispose() {
    _flip.dispose();
    super.dispose();
  }

  String _teamName(String id) =>
      id == widget.teamAId ? widget.teamAName : widget.teamBName;
  String _opponent(String id) =>
      id == widget.teamAId ? widget.teamBId : widget.teamAId;

  void _publish() {
    if (!_hasDecision) return;
    widget.onTossCompleted?.call(DigitalCoinTossResult(
      tossCallingTeamId: _caller,
      tossCall: _call,
      coinResult: _coin,
      tossWinnerTeamId: _winner!,
      tossDecision: _decision,
    ));
  }

  void _reset({required bool manual}) {
    setState(() {
      _manual = manual;
      _caller = null;
      _call = null;
      _coin = null;
      _winner = null;
      _decision = manual ? '' : 'BAT';
      _flip.reset();
    });
    widget.onTossReset?.call();
  }

  Future<void> _flipCoin() async {
    if (_flipping || _winner != null || _caller == null || _call == null)
      return;
    HapticFeedback.selectionClick();
    final result = math.Random().nextBool() ? 'HEADS' : 'TAILS';
    setState(() => _flipping = true);
    if (!MediaQuery.disableAnimationsOf(context)) {
      try {
        await _flip.forward(from: 0).orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _flipping = false;
      _coin = result;
      _winner = _call == result ? _caller : _opponent(_caller!);
    });
    _publish();
  }

  Future<void> _requestReToss() async {
    final redo = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Re-toss coin?'),
        content: const Text('This clears the current toss result.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Re-toss')),
        ],
      ),
    );
    if (redo == true && mounted) _reset(manual: false);
  }

  Widget _heading(String title, String detail) => Column(
        children: [
          Text(title,
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(detail,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 20),
        ],
      );

  Widget _choice(String label, IconData icon, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: OutlinedButton(
          onPressed: onTap,
          style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
              alignment: AlignmentDirectional.centerStart),
          child: Row(children: [
            Icon(icon, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(label)),
            const Icon(Icons.chevron_right, size: 20),
          ]),
        ),
      );

  Widget _teamChoices(ValueChanged<String> select) => Column(children: [
        _choice(widget.teamAName, Icons.shield_outlined,
            () => select(widget.teamAId)),
        _choice(widget.teamBName, Icons.shield_outlined,
            () => select(widget.teamBId)),
      ]);

  Widget _callStage() {
    if (_caller == null) {
      return Column(children: [
        _heading('Who will call?', 'Choose the team calling the coin toss.'),
        _teamChoices((id) => setState(() => _caller = id)),
      ]);
    }
    if (_call == null) {
      return Column(children: [
        _heading('Choose your call', '${_teamName(_caller!)} is calling.'),
        _choice('Heads', Icons.shield_outlined,
            () => setState(() => _call = 'HEADS')),
        _choice('Tails', Icons.sports_cricket_outlined,
            () => setState(() => _call = 'TAILS')),
        TextButton(
            onPressed: () => setState(() => _caller = null),
            child: const Text('Change calling team')),
      ]);
    }
    return Column(children: [
      _heading('Flip the coin',
          '${_teamName(_caller!)} called ${_call!.toLowerCase()}.'),
      GestureDetector(
        excludeFromSemantics: true,
        onTap: _flipCoin,
        onVerticalDragEnd: (_) => _flipCoin(),
        child: AnimatedBuilder(
          animation: _flip,
          builder: (context, _) => TurfScoreCoinWidget(
            side: _call!,
            rotationY: _flip.value * math.pi * 6,
          ),
        ),
      ),
      const SizedBox(height: 20),
      PrimaryButton(
          label: _flipping ? 'Flipping…' : 'Flip coin',
          onPressed: _flipping ? null : _flipCoin),
      TextButton(
        onPressed: _flipping ? null : () => setState(() => _call = null),
        child: const Text('Change call'),
      ),
    ]);
  }

  Widget _result(String winner) {
    final batting = _decision == 'BAT' ? winner : _opponent(winner);
    return Column(children: [
      if (_coin != null) ...[
        TurfScoreCoinWidget(side: _coin!, size: 76),
        const SizedBox(height: 12),
      ],
      _heading(
        '${_teamName(winner)} won the toss',
        _manual
            ? 'Recorded from the physical toss'
            : 'The coin landed on ${_coin!.toLowerCase()}.',
      ),
      SegmentedButton<String>(
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 'BAT', label: Text('Bat first')),
          ButtonSegment(value: 'BOWL', label: Text('Bowl first')),
        ],
        selected: {if (_decision.isNotEmpty) _decision},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;
          setState(() => _decision = selection.single);
          _publish();
        },
      ),
      if (_hasDecision) ...[
        const SizedBox(height: 16),
        AppCard(
          color: AppColors.primaryTint,
          elevated: false,
          child: Column(children: [
            _inningsSide('Batting first', _teamName(batting)),
            const Divider(height: 18),
            _inningsSide('Bowling first', _teamName(_opponent(batting))),
          ]),
        ),
      ],
      TextButton(
        onPressed: _manual ? () => _reset(manual: true) : _requestReToss,
        child: Text(_manual ? 'Change winner' : 'Re-toss'),
      ),
    ]);
  }

  Widget _inningsSide(String role, String team) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(role, style: Theme.of(context).textTheme.labelMedium),
          Text(team, style: Theme.of(context).textTheme.titleMedium),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final winner = _winner;
    final content = winner != null
        ? _result(winner)
        : _manual
            ? Column(children: [
                _heading('Who won the toss?',
                    'Choose the winner of the physical toss.'),
                _teamChoices((id) => setState(() => _winner = id)),
              ])
            : _callStage();
    return LayoutBuilder(builder: (context, constraints) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: constraints.hasBoundedHeight
                  ? math.max(0.0, constraints.maxHeight - 32)
                  : 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: AppCard(
                elevated: false,
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    content,
                    if (!_flipping && (winner == null || _manual))
                      TextButton(
                        onPressed: () => _reset(manual: !_manual),
                        child: Text(_manual
                            ? 'Use digital toss'
                            : 'Record physical toss'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
