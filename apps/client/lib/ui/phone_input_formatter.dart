import 'package:flutter/services.dart';

class PhoneInputFormatter extends TextInputFormatter {
  const PhoneInputFormatter();

  static final _nonDigits = RegExp(r'[^0-9]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!newValue.composing.isCollapsed) return newValue;

    final typed = newValue.text.trimLeft();
    final digits = typed.replaceAll(_nonDigits, '');
    final previousDigits = oldValue.text.replaceAll(_nonDigits, '');
    final removedSeparator =
        newValue.text.length < oldValue.text.length && digits == previousDigits;
    final formatted = removedSeparator
        ? (digits.length <= 1
              ? ''
              : _format('+', digits.substring(0, digits.length - 1)))
        : _format(typed, digits);
    if (formatted == newValue.text) return newValue;
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  String _format(String typed, String digits) {
    final international = typed.startsWith('+');
    if (digits.isEmpty) return international ? '+' : '';
    if (international && !digits.startsWith('7')) {
      return '+${digits.length > 15 ? digits.substring(0, 15) : digits}';
    }

    final hasPrefix =
        international || digits.startsWith('7') || digits.startsWith('8');
    final national = hasPrefix ? digits.substring(1) : digits;
    final result = StringBuffer('+7');
    for (var index = 0; index < national.length && index < 10; index++) {
      if (index == 0 || index == 3) result.write(' ');
      if (index == 6 || index == 8) result.write('-');
      result.write(national[index]);
    }
    return result.toString();
  }
}
