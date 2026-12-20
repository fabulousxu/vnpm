import Vnpm.Registry.Provenance
import Vnpm.Proofs.Object

namespace Vnpm.Registry.Provenance

open Config

theorem measured {r : Publish.Release} {hash : ByteArray} {s : Subject}
    (ok : subject r hash = .ok s) :
    r.spec.purl = .ok s.name ∧ s.sha512 = Binary.hex hash := by
  unfold subject at ok
  cases hp : r.spec.purl with
  | error e => simp [hp,Bind.bind,Except.bind] at ok
  | ok name =>
    rw [hp] at ok
    cases ok
    exact ⟨rfl,rfl⟩

theorem declared (s : Subject) :
    s.json.get? "name" = some (.str s.name) ∧
    s.json.get? "digest" = some (.obj [("sha512",.str s.sha512)]) := by
  exact ⟨rfl,rfl⟩

theorem single (s : Subject) (gl : Bool) (predicate : Json) :
    (statement s gl predicate).get? "subject" = some (.arr [s.json]) := rfl

theorem generated {s : Subject} {env : Environment} {doc : Json}
    (ok : build env s = some doc) :
    (CI.gitlab env = true ∨ CI.github env = true) ∧ doc.get? "subject" = some (.arr [s.json]) := by
  unfold build at ok
  split at ok
  · rename_i gl
    cases ok
    exact ⟨Or.inl gl,single ..⟩
  split at ok
  · rename_i gh
    cases ok
    exact ⟨Or.inr gh,single ..⟩
  contradiction

theorem disabled (s : Subject) (env : Environment) (off : env.lookup "CI" = some "false") :
    build env s = none := by
  simp [build,CI.github,CI.gitlab,CI.enabled,off]

theorem allowed_field {env : Environment} {key : String} {value : Json}
    (included : (key,value) ∈ (parameters env).fields) :
    key ∈ gitlabKeys ∧ ∃ val, env.lookup key = some val ∧ value = .str val := by
  change (key,value) ∈ ((gitlabKeys.map fun key => (key,key)).filterMap
    fun (k,var) => (env.lookup var).map (fun val => (k,Json.str val))) at included
  obtain ⟨pair,source,got⟩ := List.mem_filterMap.mp included
  obtain ⟨k,member,rfl⟩ := List.mem_map.mp source
  obtain ⟨v,src,eq⟩ := Option.map_eq_some_iff.mp got
  cases eq
  exact ⟨member,v,src,rfl⟩

theorem name_digest {s : Subject} {item : Json} (ok : compareSubject s item = .ok ()) :
    (item.get "name").string? = some s.name ∧
      ((item.get "digest").get "sha512").string? = some s.sha512 := by
  unfold compareSubject at ok
  split at ok
  · contradiction
  rename_i name
  split at ok
  · contradiction
  split at ok
  · contradiction
  split at ok
  · contradiction
  rename_i hash
  exact ⟨by simpa using name,by simpa using hash⟩

theorem inspected {s : Subject} {bundle : Json} (ok : inspect s bundle = .ok ()) :
    ∃ doc item, extract bundle = .ok doc ∧ (doc.get "subject").items = [item] ∧
      (item.get "name").string? = some s.name ∧
      ((item.get "digest").get "sha512").string? = some s.sha512 := by
  cases h : extract bundle with
  | error e => simp [inspect,h,Bind.bind,Except.bind] at ok
  | ok doc =>
    have valid : check s doc = .ok () := by simpa [inspect,h,Bind.bind,Except.bind] using ok
    unfold check at valid
    split at valid
    · contradiction
    · rename_i item selected
      exact ⟨doc,item,rfl,selected,name_digest valid⟩
    · contradiction

theorem serialized (bundle : Json) :
    (attachment bundle).get? "data" = some (.str bundle.render) ∧
      (attachment bundle).get? "length" = some (.num (Utf16.length bundle.render)) := by
  unfold attachment
  rw [Json.get_set_other (by decide),Json.get_set,Json.get_set]
  exact ⟨rfl,rfl⟩

theorem inserted (doc : Json) (r : Publish.Release) (bundle : Json) :
    ((attach doc r bundle).get "_attachments").get? (filename r) = some (attachment bundle) := by
  simp [attach,Json.get,Json.get_set]

theorem preserved (doc : Json) (r : Publish.Release) (bundle : Json) (key : String)
    (other : key ≠ filename r) :
    ((attach doc r bundle).get "_attachments").get? key = (doc.get "_attachments").get? key := by
  simp [attach,Json.get,Json.get_set,Json.get_set_other other]

end Vnpm.Registry.Provenance
