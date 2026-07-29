import 'package:flutter/material.dart';

class FootprintRouteDisclaimer extends StatelessWidget {
  const FootprintRouteDisclaimer({super.key, this.style});

  static const text = '连线为地点连接示意，不代表实际行驶、飞行或步行路线。';

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: style,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}
