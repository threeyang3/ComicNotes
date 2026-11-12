import 'support/editorial_batch_acceptance.dart';

// Tong Li Traditional Chinese black-and-white digital edition. File pages
// were checked against the printed TOCs and the first actual story images.
void main() => runEditorialBatchAcceptance(
  series: '电锯人',
  format: 'PDF',
  tocPages: const [5, 7, 7],
  filePages: const [
    [6, 59, 85, 109, 129, 149, 169],
    [8, 26, 46, 66, 86, 105, 124, 143, 165],
    [8, 27, 47, 66, 85, 105, 125, 145, 164],
  ],
  printedPages: const [
    [5, 61, 87, 111, 131, 151, 171],
    [7, 27, 47, 67, 87, 107, 127, 147, 169],
    [7, 27, 47, 67, 87, 107, 127, 147, 167],
  ],
  expectedTitles: const [
    [
      '第1話 狗與鏈鋸',
      '第2話 波奇塔的行蹤',
      '第3話 抵達東京',
      '第4話 力量',
      '第5話 揉胸部的方法',
      '第6話 使役',
      '第7話 喵子的下落',
    ],
    [
      '第8話 鏈鋸人VS蝙蝠',
      '第9話 救出',
      '第10話 叩',
      '第11話 妥協',
      '第12話 揉',
      '第13話 鎗之惡魔',
      '第14話 色色的吻',
      '第15話 無盡的8樓',
      '第16話 第一次的味道',
    ],
    [
      '第17話 殺死淀治',
      '第18話 鏈鋸VS永遠',
      '第19話 諾貝爾獎',
      '第20話 喝酒',
      '第21話 接吻的味道',
      '第22話 加倍佳棒棒糖可樂口味',
      '第23話 鎗聲',
      '第24話 詛咒',
      '第25話 幽靈、蛇、鏈鋸',
    ],
  ],
);
