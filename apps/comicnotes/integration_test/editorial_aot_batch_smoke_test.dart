import 'support/editorial_batch_acceptance.dart';

void main() => runEditorialBatchAcceptance(
  series: '进击的巨人',
  format: 'CBZ',
  filePages: const [
    [3, 57, 99, 145],
    [7, 41, 79, 115, 153],
    [7, 27, 72, 113, 159],
  ],
  tocPages: const [2, 2, 2],
);
