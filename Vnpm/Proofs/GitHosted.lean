import Vnpm.Proofs.GitRemote

namespace Vnpm.Package.GitHosted

open GitRemote Hosted Spec

theorem other (g : Git) (absent : g.hosted = none) : transport g = g := by
  simp [transport, absent]

theorem unchanged (g : Git) :
    (transport g).save = g.save ∧ (transport g).attrs = g.attrs ∧
    (transport g).hosted = g.hosted ∧ fromSpec (transport g) = fromSpec g := by
  unfold transport
  split <;> simp [fromSpec]

theorem approved_endpoint {h : Repo} {url : String} (ok : endpoint h = some url) :
    providers.lookup h.provider = some h.host ∧ h.auth = "" ∧
    Archive.safePath (h.project.splitOn "/") = true ∧ url = https h := by
  simp [endpoint, guard, Option.bind_eq_some_iff] at ok
  grind

theorem selected {g : Git} {h : Repo} {offline : Bool} {u : Endpoint}
    (found : g.hosted = some h) (ok : route offline (transport g) = .ok (.fetch u)) :
    offline = false ∧ providers.lookup h.provider = some h.host ∧
    h.auth = "" ∧ Archive.safePath (h.project.splitOn "/") = true ∧
    u.url = https h ∧ admissible u = true := by
  obtain ⟨online, _, source, valid⟩ := approved ok
  simp [transport, found] at source
  obtain ⟨domain, auth, validPath, url⟩ := approved_endpoint source
  exact ⟨online, domain, auth, validPath, url, valid⟩

theorem refused (g : Git) (h : Repo) (found : g.hosted = some h)
    (deny : h.auth ≠ "" ∨ providers.lookup h.provider ≠ some h.host ∨
      Archive.safePath (h.project.splitOn "/") = false) (offline : Bool) :
    route offline (transport g) = .error .unsupported := by
  have bad : endpoint h = none := by
    cases eq : endpoint h with
    | none => rfl
    | some s =>
      obtain ⟨domain, auth, validPath, _⟩ := approved_endpoint eq
      simp [domain, auth, validPath] at deny
  simp [transport, found, route, GitSource.localRepo, bad]

theorem discovered {g : Git} {h : Repo} {sha : GitSource.Id}
    (found : g.hosted = some h) (lookup : g.attrs.commit ≠ some sha.text) :
    GitSource.resolved (transport g) sha = identity h ++ "#" ++ sha.text := by
  simp [GitSource.resolved, transport, found, pinned, lookup, String.append_assoc]

theorem fixed {g : Git} {h : Repo} {sha : GitSource.Id}
    (found : g.hosted = some h) (known : g.attrs.commit = some sha.text) :
    GitSource.resolved (transport g) sha = identity h ++ h.ref := by
  simp [GitSource.resolved, transport, found, known, pinned]

end Vnpm.Package.GitHosted
