import Vnpm.Api.ArbQueryMatch

namespace Vnpm.Api.ArbQueryMatch
open Graph.Query

theorem warn_only_empty (expr : String) :
    validate expr = .ok (.str warning) ↔ expr = "" := by
  unfold validate
  split <;> simp_all
  split <;> simp

theorem accept_range (expr : String) :
    validate expr = .ok .null ↔ expr ≠ "" ∧ ∃ r, SemVer.Range.parse expr = some r := by
  cases h : SemVer.Range.parse expr <;> simp [validate,h] <;> split <;> simp_all

theorem invalid_expression (expr op actual : String) (bad : SemVer.Range.parse expr = none) :
    version expr op actual = .error (invalidRange expr) := by
  simp only [version,bad]
  rfl

theorem version_matches (expr op actual : String) (range : SemVer.Range)
    (valid : SemVer.Range.parse expr = some range) (answer : Bool) :
    plan (.arr [.str "version",.str expr,.str op,.str actual]) = .ok (.bool answer) ↔
    VersionTest.check {expression := expr, op} range (.obj [("version",.str actual)]) =
      .ok answer := by
  simp only [plan,version,valid]
  cases VersionTest.check {expression := expr, op} range (.obj [("version",.str actual)]) <;>
    simp [Except.mapError,bind,Except.bind,pure,Except.pure]

theorem known_operator (op expected actual : String) :
    testAttr op expected actual = .error invalid ↔ op ∉ operators := by
  unfold testAttr
  split <;> simp_all

theorem equal_attribute (expected actual : String) :
    plan (.arr [.str "attribute",.str "=",.str expected,.str actual]) =
      .ok (.bool (actual == expected)) := by
  by_cases empty : actual = ""
  · subst actual
    rfl
  simp [plan,testAttr,operators,Matcher.accepts,Package.Update.truthy,empty]

theorem prefix_attribute (expected actual : String) :
    testAttr "^=" expected actual = .ok (.bool (actual.startsWith expected)) := by
  by_cases empty : actual = ""
  · subst actual
    rfl
  simp [testAttr,operators,Matcher.accepts,Package.Update.truthy,empty]

theorem path_accepts (pattern path : String) :
    plan (.arr [.str "path",.str pattern,.str path]) = .ok (.bool true) ↔
      ∃ rest ∈ (Glob.pathParts path).foldl Glob.stepPath [Glob.pathParts pattern],
        ∀ token ∈ rest, token = "**" := by
  simp [plan,Glob.path,Glob.acceptsPath,List.any_eq_true,List.all_eq_true]

end Vnpm.Api.ArbQueryMatch
