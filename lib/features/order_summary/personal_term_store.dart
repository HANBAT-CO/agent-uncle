import 'package:sembast/sembast.dart';
import 'personal_terms.dart';

/// 기기의 전용 테이블에만 저장한다. 계정 ID가 같은 로컬·로그인 계정도 나눈다.
class PersonalTermStore {
  PersonalTermStore(
    this._db, {
    required String owner,
    required bool remote,
    required this.isCurrent,
  }) : _owner = _scope(owner, remote);

  final Database _db;
  final String _owner;
  final bool Function() isCurrent;
  static final _table = stringMapStoreFactory.store('personalOrderTerms');
  static String _scope(String owner, bool remote) {
    if (owner.trim().isEmpty) throw StateError('로그인이 필요해요.');
    return '${remote ? 'remote' : 'local'}:$owner';
  }

  static Future<void> clearFor(
    DatabaseClient txn, {
    required String owner,
    required bool remote,
  }) async {
    await _table.record(_scope(owner, remote)).delete(txn);
  }

  void _checkSession() {
    if (!isCurrent()) throw StateError('계정이 바뀌었어요. 사전을 다시 열어 주세요.');
  }

  Future<List<PersonalTerm>> _read(DatabaseClient db) async {
    _checkSession();
    final data = await _table.record(_owner).get(db);
    _checkSession();
    return [
      for (final row in (data?['terms'] as List? ?? const []).cast<Map>())
        PersonalTerm(
          PersonalTermKind.values.byName(row['kind'] as String),
          row['alias'] as String,
          row['value'] as String,
        ),
    ];
  }

  Future<PersonalTerms> load() async => PersonalTerms.from(await _read(_db));

  Future<void> save(PersonalTerm term, {PersonalTerm? replacing}) =>
      _change(replacing, term);
  Future<void> remove(PersonalTerm term) => _change(term, null);

  Future<void> _change(
    PersonalTerm? old,
    PersonalTerm? next,
  ) => _db.transaction((txn) async {
    final rows = await _read(txn);
    if (old != null) {
      final index = rows.indexWhere(
        (t) =>
            t.kind == old.kind && t.alias == old.alias && t.value == old.value,
      );
      if (index == -1) throw const FormatException('사전이 변경됐어요. 사전을 다시 열어 주세요.');
      rows.removeAt(index);
    }
    if (next != null) {
      if (rows.any((t) => t.kind == next.kind && t.key == next.key)) {
        throw const FormatException('이미 등록한 표현이에요. 사전에서 기존 표현을 수정해 주세요.');
      }
      rows.add(next);
    }
    final record = _table.record(_owner);
    if (rows.isEmpty) {
      await record.delete(txn);
    } else {
      await record.put(txn, {
        'terms': [
          for (final t in rows)
            {'kind': t.kind.name, 'alias': t.alias, 'value': t.value},
        ],
      });
    }
    _checkSession();
  });
}
