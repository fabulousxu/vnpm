import Vnpm.Archive.GitArchive
import Vnpm.Proofs.GitHosted
import Vnpm.Runtime.Http
import Vnpm.Proofs.GitSource

namespace Vnpm.Archive.GitArchive

open Package GitTree

theorem fixed_origin {g : Spec.Git} {name : Option String} {item : Fixed}
    (ok : fixed g name = some item) :
    ∃ (h : Hosted.Repo) (dest : GitRemote.Endpoint),
      g.hosted = some h ∧ Hosted.providers.lookup h.provider = some h.host ∧ h.auth = "" ∧
      GitRemote.admissible dest = true ∧ dest.url = GitHosted.https h ∧
      g.attrs.commit = some item.sha.text ∧ GitSource.validId item.sha.text = true ∧
      address h = some item.target.url ∧ item.target.expected = none ∧
      item.target.packageId = GitSource.resolved g item.sha := by
  simp [fixed, Option.bind_eq_some_iff] at ok
  obtain ⟨h, hosted, next⟩ := ok
  split at next <;> try contradiction
  rename_i u accepted
  simp [GitSource.id?, Option.bind_eq_some_iff] at next
  have good := GitHosted.selected hosted accepted
  refine ⟨h, u, hosted, good.2.1, good.2.2.1, good.2.2.2.2.2, good.2.2.2.2.1, ?_⟩
  grind

theorem unpinned (g : Spec.Git) (name : Option String) (absent : g.attrs.commit = none) :
    fixed g name = none := by
  cases h : fixed g name with
  | none => rfl
  | some f =>
    obtain ⟨_, _, _, _, _, _, _, commit, _⟩ := fixed_origin h
    simp [absent] at commit

theorem confined {root : String} {e : Entry} {b : Item}
    (ok : admitted root e = some b) :
    e.directory = false ∧ contained b.name = true ∧
    (root = "" ∧ b.name = e.path.text ∨ e.path.text.startsWith (root ++ "/") = true ∧
      b.name = (e.path.text.drop (root.length + 1)).toString) ∧
      (b.mode = 0o644 ∨ b.mode = 0o755) := by
  simp [admitted, guard, Option.bind_eq_some_iff] at ok
  obtain ⟨notDir, name, found, rfl⟩ := ok
  exact ⟨notDir, (relative_safe _ _ _ found).1, (relative_safe _ _ _ found).2, by dsimp; split <;> simp⟩

end Vnpm.Archive.GitArchive

namespace Vnpm.Runtime.HttpClient

open Registry.Http

theorem public_no_credentials {defaults : Headers} {req : Request} {key value : String}
    (found : (key,value) ∈ (publicRequest defaults req).headers) :
    Registry.ResponseCache.sensitive key = false ∧
    ((key,value) ∈ req.headers ∨ (key,value) ∈ defaults ∧ req.headers.lookup key = none) := by
  simp [publicRequest] at found
  simp
  grind

end Vnpm.Runtime.HttpClient
