import Vnpm.Exec.Git

namespace Vnpm.Exec.Git

open Package

theorem pin_identity (dir : String) (g : Spec.Git) (sha : GitSource.Id) (pinned : Spec.Git)
    (ok : pin? dir g sha = some pinned) :
    pinned.fetch = g.fetch ∧ pinned.attrs.commit = some sha.text ∧
      GitSource.rawFolder pinned.attrs = GitSource.installFolder g.attrs := by
  simp [pin?,Option.bind_eq_some_iff,guard] at ok
  exact ok.2

theorem inspected_identity (dir g address refs agent delays a)
    (ok : inspected dir g address refs agent delays = some a) :
    a.source = g ∧ GitSource.validId a.inspection.commit.text ∧
    GitSource.resolved g a.inspection.commit = address ∧
    (GitSource.validId (g.attrs.commit.getD "") →
      g.attrs.commit.getD "" = a.inspection.commit.text) ∧
    a.pinned.fetch = g.fetch ∧ a.pinned.attrs.commit = some a.inspection.commit.text ∧
    GitSource.rawFolder a.pinned.attrs = GitSource.installFolder g.attrs := by
  simp [inspected,Option.bind_eq_some_iff,guard,GitSource.verify] at ok
  obtain ⟨_,_,sha,_,⟨matchId,same⟩,pinned,bind,rfl⟩ := ok
  exact ⟨rfl,sha.valid,same,fun h => matchId.resolve_left (by simp [h]),pin_identity _ _ _ _ bind⟩

theorem selected_iff (cache : Graph.Map Manifest) (missing : List Need) (add : List String) (a : Grant) :
    a ∈ selected cache missing add ↔
    ∃ n ∈ missing, n.source ∈ add ∧ ∃ item, cache[n.spec.request.raw]? = some item ∧ item.grant = some a := by
  simp [selected,List.mem_filterMap,guard,Option.bind_eq_some_iff]

theorem active_request (cache : Graph.Map Manifest) (missing : List Need) (add : List String)
    (g : Spec.Git) (checked : GitRemote.Inspection)
    (found : lookup (selected cache missing add) g = some checked) :
    ∃ n ∈ missing, n.source ∈ add ∧ ∃ item, cache[n.spec.request.raw]? = some item ∧
      ∃ a, item.grant = some a ∧ (g = a.source ∨ g = a.pinned) ∧ a.inspection = checked := by
  obtain ⟨a,ha,eq⟩ := Option.map_eq_some_iff.mp found
  obtain ⟨n,inList,toInstall,item,entry,grant⟩ :=
    (selected_iff ..).mp (List.mem_of_find?_eq_some ha)
  exact ⟨n,inList,toInstall,item,entry,a,grant,by simpa [accepts] using List.find?_some ha,eq⟩

end Vnpm.Exec.Git
