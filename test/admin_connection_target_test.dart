import 'package:flutter_test/flutter_test.dart';
import 'package:passpace_mobile/admin/admin_screen.dart';

void main() {
  test('서버가 보낸 종류로 표시한다', () {
    expect(
      connectionTarget({
        'serverKind': 'DOCKER',
        'dbKind': 'TEAM',
      }, 'http://100.112.211.106:8102'),
      '팀 서버(도커) · 팀 공용 DB · http://100.112.211.106:8102',
    );
    expect(
      connectionTarget({
        'serverKind': 'LOCAL',
        'dbKind': 'TEAM',
      }, 'http://10.0.2.2:8080'),
      '내 PC 서버 · 팀 공용 DB · http://10.0.2.2:8080',
    );
    expect(
      connectionTarget({
        'serverKind': 'LOCAL',
        'dbKind': 'LOCAL',
      }, 'http://10.0.2.2:8080'),
      '내 PC 서버 · 내 PC DB · http://10.0.2.2:8080',
    );
  });

  test('옛 서버면 앱 주소로 짐작한다', () {
    expect(
      connectionTarget({}, 'http://100.112.211.106:8102'),
      '팀 서버(도커) · http://100.112.211.106:8102',
    );
    expect(
      connectionTarget(null, 'http://10.0.2.2:8080'),
      '내 PC 서버 · http://10.0.2.2:8080',
    );
  });
}
