import Vnpm.Graph.Tree

namespace Vnpm.Graph.Ancestors

open Config

/-- Stop at the nearest directory containing both the package and the project.
    Regular descendants never probe outside the project. -/
def directories (root path : String) : List String :=
  let dirs := Path.ancestors path
  let common := (dirs.find? (Path.ancestors root).contains).getD "/"
  dirs.tail.takeWhile fun p => p == common || p.startsWith (common ++ "/") || common == "/"

def first (contains : String → Bool) (root path : String) : Option String :=
  (directories root path).find? contains

end Vnpm.Graph.Ancestors
