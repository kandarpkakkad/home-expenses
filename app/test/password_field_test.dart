import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/password_field.dart';

void main() {
  testWidgets('eye icon toggles password visibility', (tester) async {
    final ctl = TextEditingController(text: 'secret123');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PasswordField(controller: ctl, label: 'Password'))));
    TextField field() => tester.widget<TextField>(find.byType(TextField));

    expect(field().obscureText, isTrue);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();
    expect(field().obscureText, isFalse);
    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pump();
    expect(field().obscureText, isTrue);
  });
}
