/// Which animal the person's companion is. Chosen at first run, changeable in Settings.
/// Only the species and the name are stored; nothing else about the pet depends on them.
enum PetSpecies {
  dog('dog'),
  cat('cat');

  const PetSpecies(this.id);
  final String id;

  /// Anything unknown (old data, a future species) falls back to the puppy.
  static PetSpecies fromId(Object? id) => id == 'cat' ? PetSpecies.cat : PetSpecies.dog;
}
