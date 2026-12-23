import Vnpm.Graph.Tree

namespace Vnpm.Graph.Ancestors

open Config

/-- The upstream boundary test treats a leading ".." followed by
    either separator as an ascent, even for a literal backslash on POSIX.
    With only a filesystem root in common, its bound is the empty string. -/
def within (common p : String) : Bool :=
  common == "/" || p == common ||
    (p.startsWith (common ++ "/") && !p.startsWith (common ++ "/..\\"))

/-- Stop at the nearest directory containing both the package and the project.
    Regular descendants never probe outside the project. -/
def directories (root path : String) : List String :=
  let dirs := Path.ancestors path
  let common := (dirs.find? (Path.ancestors root).contains).getD "/"
  dirs.tail.takeWhile (within common)

def first (contains : String → Bool) (root path : String) : Option String :=
  (directories root path).find? contains

end Vnpm.Graph.Ancestors
