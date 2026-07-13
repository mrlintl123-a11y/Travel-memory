/// A deliberately finite, product-owned fallback catalog of common places.
///
/// It is not a global search index. Online providers are always attempted
/// first, and callers label results as the "离线有限目录". Coordinates are
/// WGS84 and are never used as fixtures for online-provider tests.
class OfflinePlaceRecord {
  const OfflinePlaceRecord({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.city,
    this.region,
    this.country,
    this.address,
    this.countryCode,
    this.administrativeArea,
    this.subAdministrativeArea,
    this.district,
    this.poiType,
    this.searchTerms = const [],
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? city;
  final String? region;
  final String? country;
  final String? address;
  final String? countryCode;
  final String? administrativeArea;
  final String? subAdministrativeArea;
  final String? district;
  final String? poiType;
  final List<String> searchTerms;
}

const offlinePlaceDirectory = <OfflinePlaceRecord>[
  OfflinePlaceRecord(
    id: 'tokyo-tower',
    name: '东京塔',
    city: '东京',
    region: '东京都',
    administrativeArea: '东京都',
    district: '港区',
    country: '日本',
    countryCode: 'JP',
    address: '东京都港区芝公园4丁目2-8',
    lat: 35.658581,
    lng: 139.745438,
    searchTerms: ['Tokyo Tower', '東京タワー'],
  ),
  OfflinePlaceRecord(
    id: 'tokyo-tower-foot-town',
    name: '东京塔 FootTown',
    city: '东京',
    region: '东京都',
    administrativeArea: '东京都',
    district: '港区',
    country: '日本',
    countryCode: 'JP',
    address: '东京塔塔下商业区',
    lat: 35.658719,
    lng: 139.745463,
    searchTerms: ['Tokyo Tower'],
  ),
  OfflinePlaceRecord(
    id: 'kawaguchiko',
    name: '富士山河口湖',
    city: '富士河口湖町',
    region: '山梨县',
    administrativeArea: '山梨县',
    country: '日本',
    countryCode: 'JP',
    address: '山梨县南都留郡富士河口湖町',
    lat: 35.517094,
    lng: 138.751778,
    searchTerms: ['河口湖', 'Lake Kawaguchi', 'Kawaguchiko', '富士山'],
  ),
  OfflinePlaceRecord(
    id: 'hong-kong-central',
    name: '香港中环',
    city: '香港',
    region: '香港特别行政区',
    administrativeArea: '香港特别行政区',
    district: '中西区',
    country: '中国',
    countryCode: 'CN',
    address: '香港岛中环',
    lat: 22.281916,
    lng: 114.158849,
    searchTerms: ['Central Hong Kong', '中環'],
  ),
  OfflinePlaceRecord(
    id: 'central-pier',
    name: '中环码头',
    city: '香港',
    region: '香港特别行政区',
    administrativeArea: '香港特别行政区',
    district: '中西区',
    country: '中国',
    countryCode: 'CN',
    address: '香港岛中环民光街',
    lat: 22.287693,
    lng: 114.158120,
    searchTerms: ['Central Pier', '中環碼頭'],
  ),
  OfflinePlaceRecord(
    id: 'guangzhou-dongshankou',
    name: '广州东山口',
    city: '广州',
    region: '广东省',
    administrativeArea: '广东省',
    district: '越秀区',
    country: '中国',
    countryCode: 'CN',
    address: '广州市越秀区署前路一带',
    lat: 23.123238,
    lng: 113.295563,
    searchTerms: ['东山口', 'Dongshankou'],
  ),
  OfflinePlaceRecord(
    id: 'sydney-opera-house',
    name: '悉尼歌剧院',
    city: '悉尼',
    region: '新南威尔士州',
    administrativeArea: '新南威尔士州',
    country: '澳大利亚',
    countryCode: 'AU',
    address: 'Bennelong Point, Sydney NSW',
    lat: -33.856784,
    lng: 151.215297,
    searchTerms: ['Sydney Opera House'],
  ),
  OfflinePlaceRecord(
    id: 'west-lake',
    name: '西湖',
    city: '杭州',
    region: '浙江省',
    administrativeArea: '浙江省',
    district: '西湖区',
    country: '中国',
    countryCode: 'CN',
    address: '杭州市西湖区龙井路1号',
    lat: 30.242842,
    lng: 120.151506,
    searchTerms: ['杭州西湖', 'West Lake'],
  ),
  OfflinePlaceRecord(
    id: 'forbidden-city',
    name: '故宫博物院',
    city: '北京',
    region: '北京市',
    administrativeArea: '北京市',
    district: '东城区',
    country: '中国',
    countryCode: 'CN',
    address: '北京市东城区景山前街4号',
    lat: 39.916345,
    lng: 116.397155,
    searchTerms: ['故宫', 'Forbidden City'],
  ),
  OfflinePlaceRecord(
    id: 'the-bund',
    name: '外滩',
    city: '上海',
    region: '上海市',
    administrativeArea: '上海市',
    district: '黄浦区',
    country: '中国',
    countryCode: 'CN',
    address: '上海市黄浦区中山东一路',
    lat: 31.240357,
    lng: 121.490592,
    searchTerms: ['上海外滩', 'The Bund'],
  ),
];
