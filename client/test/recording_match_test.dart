import 'package:flutter_test/flutter_test.dart';
import 'package:xmusic/recording_match.dart';

void main() {
  const target = {'title': 'First', 'artist': 'Band', 'duration': 220};
  const live = {'title': 'First (Live)', 'artist': 'Band', 'duration': 225};
  test('identifies an exact recording among alternate versions', () {
    expect(recordingChoices(target, [live, target]).choices, [target]);
    expect(recordingChoices(target, [live, target]).certain, isTrue);
    expect(recordingChoices(target, [target, target]).certain, isFalse);
    expect(recordingChoices(target, [live]).certain, isFalse);
    expect(
      recordingChoices(target, [
        {'title': 'Other'},
      ]).choices,
      isEmpty,
    );
    expect(
      recordingChoices(target, [
        {...target, 'source': 'Live Music Archive'},
      ]).certain,
      isFalse,
    );
  });
}
