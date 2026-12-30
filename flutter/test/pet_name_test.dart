import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/pet_name_blocklist.dart';
import 'package:gaamtachi/domain/pet_name.dart';

void main() {
  // Same cases as the JavaScript port that was run to check the algorithm.
  final cases = <List<Object?>>[
    ['Gaâmtachi', null],
    ['Mực', null],
    ['Tèo', null],
    ['Gạo Nếp', null],
    ['Mochi', null],
    ['Kem 2', null],
    ['O\'Neil', null],
    ['Scunthorpe', null],
    ['Shi Tzu', null],
    ['Shitzu', null],
    ['Dẻo', null],
    ['Lon', null],
    ['Tít', null],
    ['Mít Mè', null],
    ['Assam', null],
    ['Cumin', null],
    ['Sexton', null],
    ['Cocktail', null],
    ['Grape', null],
    ['Rapunzel', null],
    ['Niger', null],
    ['Pride', null],
    ['Gay Pride', null],
    ['M0chi', null],
    ['Bi 1', null],
    ['Su 5', null],
    ['Classy', null],
    ['Hunter', null],
    ['', PetNameProblem.missing],
    ['Bo\u0302ng', null],
    ['Ga\u0302mtachi', null],
    ['Edit Me', null],
    ['fuck', PetNameProblem.notAllowed],
    ['F u c k', PetNameProblem.notAllowed],
    ['fuuuck', PetNameProblem.notAllowed],
    ['FUCK', PetNameProblem.notAllowed],
    ['N1gg3r', PetNameProblem.notAllowed],
    ['Đ ụ M ẹ', PetNameProblem.notAllowed],
    ['ĐM', PetNameProblem.notAllowed],
    ['dmmmm', PetNameProblem.notAllowed],
    ['D m m', PetNameProblem.notAllowed],
    ['Địt mẹ', PetNameProblem.notAllowed],
    ['Vcl', PetNameProblem.notAllowed],
    ['Dick', PetNameProblem.notAllowed],
    ['Pussy', PetNameProblem.notAllowed],
    ['Ass', PetNameProblem.notAllowed],
    ['d1t', PetNameProblem.notAllowed],
    ['bitch', PetNameProblem.notAllowed],
    ['Hitler', PetNameProblem.notAllowed],
    ['Cai Lon', PetNameProblem.notAllowed],
    ['Cái Lồn', PetNameProblem.notAllowed],
    ['HIV', PetNameProblem.healthTerm],
    ['PrEP', PetNameProblem.healthTerm],
    ['Bé Prep', PetNameProblem.healthTerm],
    ['Gaâmtachi 12345', PetNameProblem.contactInfo],
    ['0901234567', PetNameProblem.contactInfo],
    ['a@b', PetNameProblem.contactInfo],
    ['Gaâmtachi😀', PetNameProblem.badCharacters],
    ['f.u.c.k', PetNameProblem.badCharacters],
    ['Бông', PetNameProblem.badCharacters],
    ['A', PetNameProblem.tooShort],
    ['   ', PetNameProblem.missing],
    ['Abcdefghijklmnopq', PetNameProblem.tooLong],
  ];

  test('each case gets the expected verdict', () {
    for (final c in cases) {
      expect(PetNameFilter.check(c[0]! as String).problem, c[1], reason: 'name: ${c[0]}');
    }
  });

  test('every list entry is already folded (lowercase, no accents, letters only)', () {
    for (final list in [kBlockedContains, kBlockedWords, kInnocentContains, kHealthWords]) {
      for (final e in list) {
        expect(PetNameFilter.fold(e), e, reason: e);
      }
    }
  });

  test('a good name is returned cleaned', () {
    final r = PetNameFilter.check('  Gạo   Nếp ');
    expect(r.ok, isTrue);
    expect(r.name, 'Gạo Nếp');
  });
}
