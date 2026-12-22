import Vnpm.Lifecycle.AllowScripts

namespace Vnpm.Lifecycle.GitScope

open Package ScriptIdentity

theorem accepted {repo key : Spec.Git} (ok : gitPolicy repo key false = true) :
    ∃ path, GitSource.folder key.attrs = some path ∧ GitSource.folder repo.attrs = some path ∧
      canonical key path = true ∧ repo.attrs.range = none ∧ repo.attrs.warnings = [] ∧
      revision (repo.attrs.commit.getD "") (key.attrs.commit.getD "") = true := by
  simp [gitPolicy,grant] at ok
  split at ok
  · contradiction
  · rename_i path found
    simp at ok
    obtain ⟨⟨⟨⟨form,dir⟩,noRange⟩,clean⟩,ref⟩ := ok
    exact ⟨path,found,dir,form,noRange,clean,ref⟩

theorem different {repo key : Spec.Git}
    (h : GitSource.folder repo.attrs ≠ GitSource.folder key.attrs) :
    gitPolicy repo key false = false := by
  cases ok : gitPolicy repo key false with
  | false => rfl
  | true =>
    obtain ⟨_,left,right,_⟩ := accepted ok
    exact (h (right.trans left.symm)).elim

theorem unambiguous {repo key : Spec.Git} (ok : gitPolicy repo key false = true) :
    key.attrs.range = none ∧ key.attrs.warnings = [] := by
  obtain ⟨_,_,_,form,_⟩ := accepted ok
  simp only [canonical,Bool.and_eq_true,Option.isNone_iff_eq_none,List.isEmpty_iff] at form
  exact form.1

theorem not_broadened {repo key : Spec.Git} (ok : gitPolicy repo key false = true)
    (empty : key.attrs.commit.getD "" = "") (root : GitSource.folder key.attrs = some "") :
    (key.save.splitOn "#").length = 1 := by
  obtain ⟨path,found,_,form,_⟩ := accepted ok
  have : path = "" := Option.some.inj (found.symm.trans root)
  simp [canonical,this,empty] at form
  exact form.2

theorem prefix_length {repo key : Spec.Git} (ok : gitPolicy repo key false = true)
    (specified : key.attrs.commit.getD "" ≠ "")
    (shortened : repo.attrs.commit.getD "" ≠ key.attrs.commit.getD "") :
    7 ≤ (key.attrs.commit.getD "").length ∧
      (repo.attrs.commit.getD "").startsWith (key.attrs.commit.getD "") = true := by
  obtain ⟨_,_,_,_,_,_,ref⟩ := accepted ok
  simp [revision,shortened,specified] at ref
  exact ⟨ref.1.1,by simpa using ref.2⟩

theorem retained_denial (repo key : Spec.Git)
    (prior : (gitRef repo).startsWith (gitRef key) = true) : gitPolicy repo key true = true := by
  simp [gitPolicy,prior]

theorem denied_if_grantable {repo key : Spec.Git} (grantable : gitPolicy repo key false = true) :
    gitPolicy repo key true = true := by
  simp [gitPolicy] at grantable
  simp [gitPolicy,grantable]

theorem matched_grant {resolved : String} {key : Spec.Git} (ok : gitMatch resolved key false = true) :
    ∃ spec repo path, Spec.parse ⟨"/","/"⟩ resolved = .ok spec ∧ spec.source = .git repo ∧
      GitSource.folder key.attrs = some path ∧ GitSource.folder repo.attrs = some path ∧
      key.attrs.range = none ∧ key.attrs.warnings = [] := by
  simp only [gitMatch,Id.run] at ok
  split at ok
  · contradiction
  split at ok
  · split at ok
    · rename_i spec parsed _ repo kind
      have allowed := (Bool.and_eq_true _ _).mp ok |>.2
      obtain ⟨path,found,dir,_⟩ := accepted allowed
      exact ⟨spec,repo,path,parsed,kind,found,dir,unambiguous allowed⟩
    · contradiction
  · contradiction

theorem parsed_scope (s : Subject) (req : Spec.Request) (key : Spec.Git)
    (ok : matchParsed s ⟨req,.git key⟩ false = true) :
    ∃ spec repo path, Spec.parse ⟨"/","/"⟩ s.resolved = .ok spec ∧ spec.source = .git repo ∧
      GitSource.folder key.attrs = some path ∧ GitSource.folder repo.attrs = some path ∧
      key.attrs.range = none ∧ key.attrs.warnings = [] :=
  matched_grant (key := {key with save := req.rawSpec}) ok

theorem scoped_address (g : Spec.Git) (id : GitSource.Id) (dir : String)
    (moving : g.attrs.commit ≠ some id.text) (sub : dir ≠ "") :
    GitSource.scopedAddress g id dir = GitSource.resolved g id ++ "::path:" ++ dir := by
  simp [GitSource.scopedAddress,moving,sub]

end Vnpm.Lifecycle.GitScope
