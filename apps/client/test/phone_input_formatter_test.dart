import 'package:astatvpn/ui/phone_input_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

String format(String oldText, String newText) => const PhoneInputFormatter()
    .formatEditUpdate(
      TextEditingValue(text: oldText),
      TextEditingValue(text: newText),
    )
    .text;

void main() {
  test('повторяет формат сайта при наборе номера с 8 или 9', () {
    expect(format('', '8'), '+7');
    expect(format('', '9'), '+7 9');
    expect(format('+7', '+79'), '+7 9');
    expect(format('', '8 (900) 123-45-67'), '+7 900 123-45-67');
    expect(format('', '900123456799'), '+7 900 123-45-67');
  });

  test(
    'удаляет цифру при стирании разделителя и сохраняет иностранный код',
    () {
      expect(format('+7 900 123-4', '+7 900 1234'), '+7 900 123');
      expect(format('+7', '+'), '+');
      expect(format('', '+49 (151) 23456789'), '+4915123456789');
    },
  );
}
