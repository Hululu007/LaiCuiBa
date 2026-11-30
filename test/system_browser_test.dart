import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/system_browser.dart';

void main() {
  test('windows hands the exact loopback panel URL to ShellExecute', () {
    expect(
      windowsBrowserArguments(Uri.parse('http://127.0.0.1:2334/website')),
      <String>['/c', 'start', '', 'http://127.0.0.1:2334/website'],
    );
  });

  test('the empty start title keeps the URL as the thing being opened', () {
    // `start` takes an optional quoted title. Without the empty placeholder a
    // URL with a colon would be parsed as the title and nothing would open.
    final args = windowsBrowserArguments(Uri.parse('https://example.com/x'));
    expect(args[0], '/c');
    expect(args[1], 'start');
    expect(args[2], '');
    expect(args.last, 'https://example.com/x');
  });
}
