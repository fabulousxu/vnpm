import Vnpm.Package.Spec.Git

namespace Vnpm.Package.GitSource

open Spec

def validId (s : String) : Bool :=
  (s.length == 40 || s.length == 64) &&
    s.toList.all (fun c => c.isDigit || ('a' ≤ c && c ≤ 'f'))

/-- npm-package-arg prefixes the selector with a slash. Strip only the
    outer separators when preserving the selector's authorization identity. -/
def rawFolder (attrs : GitAttributes) : String :=
  (((attrs.subdir.getD "").dropWhile (· == '/')).dropEndWhile (· == '/')).toString

/-- An explicit revision (including HEAD) or version range binds the
    installation to the chosen package directory. The bare #path: form
    retains npm's public-address behavior. Authorization stays separate. -/
def bindDirectory (attrs : GitAttributes) : Bool :=
  !((rawFolder attrs).isEmpty) &&
    (attrs.commit.any (!·.isEmpty) || attrs.range.any (!·.isEmpty))

def installFolder (attrs : GitAttributes) : String :=
  if bindDirectory attrs then rawFolder attrs else ""

/-- A resolved subpackage carries both an immutable commit and its
    directory. For root-only observations dep-valid also accepts an
    unresolved ref. Compare complete object IDs whenever both are known. -/
def matchesResolution (request actual : GitAttributes) : Bool :=
  let expected := installFolder request
  let id := actual.commit.getD ""
  let ref := request.commit.getD ""
  expected == rawFolder actual &&
    (if validId id then !validId ref || ref == id else expected.isEmpty)

end Vnpm.Package.GitSource
