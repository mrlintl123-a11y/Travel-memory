import 'package:flutter/material.dart';

class TravelPlaybackDisclaimer extends StatelessWidget {
  const TravelPlaybackDisclaimer({
    super.key,
    this.compact = false,
  });

  static const text = '回放按记录时间顺序逐项展示地点，不代表真实行程轨迹或停留时长。';

  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Semantics(
        label: text,
        button: true,
        child: ExcludeSemantics(
          child: Tooltip(
            message: text,
            child: IconButton(
              key: const ValueKey('playback_disclaimer_info'),
              constraints: const BoxConstraints.tightFor(
                width: 48,
                height: 48,
              ),
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text(text)),
                );
              },
              icon: const Icon(Icons.info_outline),
            ),
          ),
        ),
      );
    }

    return Semantics(
      label: text,
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline, size: 16),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
