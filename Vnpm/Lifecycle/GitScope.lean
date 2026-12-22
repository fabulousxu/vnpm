import Vnpm.Package.GitSource

namespace Vnpm.Lifecycle.GitScope

open Package

/-- A Git authorization is not a dependency selector. Do not turn a
    range, an unknown attribute, or a lossy parse into a repository grant.
    In particular gitAttributes accepts (and truncates) extra ':' fields. -/
def canonical (key : Spec.Git) (path : String) : Bool :=
  let commit := key.attrs.commit.getD ""
  let suffix := if path.isEmpty then "" else
    (if commit.isEmpty then "" else "::") ++ "path:" ++ path
  let parts := key.save.splitOn "#"
  let expected := commit ++ suffix
  key.attrs.range.isNone && key.attrs.warnings.isEmpty &&
    (if expected.isEmpty then parts.length == 1 else parts.drop 1 == [expected])

def revision (actual wanted : String) : Bool :=
  wanted.isEmpty || actual == wanted ||
    (7 ≤ wanted.length && wanted.toList.all (fun c => c.isDigit || ('a' ≤ c && c ≤ 'f')) &&
      actual.startsWith wanted)

/-- Resolve the requested directory on both sides. A root grant is not
    permission for arbitrary packages in the same repository. -/
def grant (repo key : Spec.Git) : Bool :=
  match GitSource.folder key.attrs with
  | none => false
  | some path =>
    canonical key path && GitSource.folder repo.attrs == some path &&
      repo.attrs.range.isNone && repo.attrs.warnings.isEmpty &&
      revision (repo.attrs.commit.getD "") (key.attrs.commit.getD "")

end Vnpm.Lifecycle.GitScope
