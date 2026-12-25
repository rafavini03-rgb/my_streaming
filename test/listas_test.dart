import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meu_streaming/ui/side_scroll.dart';

void main() {
  testWidgets('lista de lado: setas e arrastar com o mouse', (t) async {
    late ScrollController c;
    var taps = 0;
    await t.pumpWidget(MaterialApp(
        scrollBehavior: const DragScroll(),
        home: Scaffold(
            body: SizedBox(
                height: 100,
                child: SideScroll(
                    arrows: true,
                    builder: (x) => ListView(controller: c = x, scrollDirection: Axis.horizontal, children: [
                          for (var i = 0; i < 20; i++) GestureDetector(onTap: () => taps++, child: Container(width: 100, color: Colors.red)),
                        ]))))));
    await t.pumpAndSettle();
    expect([find.byIcon(Icons.chevron_left).evaluate().length, find.byIcon(Icons.chevron_right).evaluate().length], [0, 1]);
    await t.tap(find.byIcon(Icons.chevron_right));
    await t.pumpAndSettle();
    expect([c.offset, find.byIcon(Icons.chevron_left).evaluate().length], [640, 1]);
    await t.drag(find.byType(ListView), const Offset(-300, 0), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(c.offset, greaterThan(900));
    c.jumpTo(c.position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(taps, 0, reason: 'arrastar ou usar a seta não abre o filme');
  });
}
