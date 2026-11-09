// Selected public fields from Bangumi's official API, checked 2026-11-09:
// https://api.bgm.tv/v0/subjects/25402
// https://api.bgm.tv/v0/subjects/16606
// https://api.bgm.tv/v0/subjects/377599
// Both search and detail responses contain these classification fields.
// Omit summaries, artwork, ratings and user-generated tags from the fixtures.
const bangumiNausicaa = <String, dynamic>{
  'id': 25402,
  'type': 1,
  'series': true,
  'platform': '漫画',
  'name': '風の谷のナウシカ',
  'name_cn': '风之谷的娜乌西卡',
  'date': '1982-09-25',
  'volumes': 7,
  'eps': 59,
  'meta_tags': ['日本', '漫画', '奇幻', '原创', '系列', '已完结'],
  'infobox': [
    {'key': '作者', 'value': '宮崎駿'},
    {'key': '出版社', 'value': '徳間書店'},
    {'key': '册数', 'value': '7'},
    {'key': '结束', 'value': '1994-02-10(1994年3月号)'},
  ],
};

const bangumiNausicaaVolume = <String, dynamic>{
  'id': 16606,
  'type': 1,
  'series': false,
  'platform': '漫画',
  'name': '風の谷のナウシカ (1)',
  'name_cn': '风之谷 1',
  'date': '1982-09-25',
  'volumes': 0,
  'eps': 8,
  'meta_tags': <String>[],
  'infobox': [
    {'key': '作者', 'value': '宮崎駿'},
    {'key': '出版社', 'value': '德間書店'},
    {'key': '话数', 'value': '8(1-8)'},
  ],
};

const bangumiGoodbyeEri = <String, dynamic>{
  'id': 377599,
  'type': 1,
  'series': false,
  'platform': '漫画',
  'name': 'さよなら絵梨',
  'name_cn': '再见绘梨',
  'date': '2022-07-04',
  'volumes': 0,
  'eps': 1,
  'meta_tags': ['日本', '漫画', '原创', '单行本'],
  'infobox': [
    {
      'key': '别名',
      'value': [
        {'k': '非官方', 'v': '永别了 绘梨'},
        {'k': '非官方', 'v': '再见了绘梨'},
        {'k': '非官方', 'v': 'Goodbye, Eri'},
      ],
    },
    {'key': '作者', 'value': '藤本タツキ'},
    {'key': '出版社', 'value': '集英社'},
    {'key': '话数', 'value': '1'},
    {'key': '发表日期', 'value': '2022-04-11'},
    {
      'key': '版本:东立版',
      'value': [
        {'k': '版本名', 'v': '再見繪梨'},
        {'k': '出版社', 'v': '東立出版社'},
      ],
    },
  ],
};
