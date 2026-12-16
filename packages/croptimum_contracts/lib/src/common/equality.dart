/// Value equality for collections. Internal to this package.
library;

bool sameList(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool sameMap(Map<String, Object?> a, Map<String, Object?> b) =>
    a.length == b.length &&
    a.keys.every((key) => b.containsKey(key) && a[key] == b[key]);
