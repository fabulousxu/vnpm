import Vnpm.Registry.Owner
import Vnpm.Commands.Owner
import Vnpm.Runtime.AccountRequest
import Vnpm.Runtime.AccountCompletion

namespace Vnpm.Registry.Owner

theorem unchanged_iff (op : Action) (user : String) (profile : Json) (owners : List Json) :
    (OwnerCommand.unchanged? op user owners).isSome = true ↔ edit op user profile owners = .ok none := by
  have found : owners.any (hasName user) = (owners.find? (hasName user)).isSome :=
    List.isSome_find?.symm
  cases op <;> cases h : owners.find? (hasName user) <;>
    simp [OwnerCommand.unchanged?,edit,found,h]
  split <;> simp

theorem unchanged_plan {op : Action} {user name : String} {profile pkg : Json}
    (ok : plan op user name profile pkg = .ok none) :
    (OwnerCommand.unchanged? op user (pkg.get "maintainers").items).isSome = true := by
  apply (unchanged_iff op user profile _).mpr
  unfold plan at ok
  dsimp only at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok
  · contradiction
  · assumption
  · split at ok <;> try contradiction
    split at ok <;> cases ok

theorem hidden_field {s : String} (hidden : Http.safeValue s = false ∨ CLI.Trace.sensitive s = true) :
    CLI.Trace.registryField s = "***" := by
  rcases hidden with h | h <;> simp [CLI.Trace.registryField,h]

theorem hidden_path (base part first second : String) (r : Http.Response) (elapsed : Nat)
    (rev : Option String)
    (hidden : CLI.Trace.sensitive base = true ∨ CLI.Trace.sensitive part = true ∨
      rev.any CLI.Trace.sensitive = true) :
    OwnerCommand.httpEvent base part first r elapsed rev =
      OwnerCommand.httpEvent base part second r elapsed rev := by
  simp only [OwnerCommand.httpEvent, CLI.Trace.hidden_registry_path base part _ rev hidden]

/-- Only status and attempt count from the response may affect this event. -/
theorem response_private (base part url : String) (r s : Http.Response) (elapsed : Nat)
    (rev : Option String) (status : r.status = s.status) (attempts : r.attempts = s.attempts) :
    OwnerCommand.httpEvent base part url r elapsed rev =
      OwnerCommand.httpEvent base part url s elapsed rev := by
  simp [OwnerCommand.httpEvent,FetchLog.line,status,attempts]

theorem existing {name : String} {owners : List Json} {x : Json}
    (mem : x ∈ owners) (same : x.text "name" = name) (profile : Json) :
    edit .add name profile owners = .ok none := by
  have h : owners.any (hasName name) = true := List.any_eq_true.mpr ⟨x,mem,by simp [hasName,same]⟩
  simp [edit,h]

theorem addition {name : String} {profile : Json} {owners next : List Json}
    (ok : edit .add name profile owners = .ok (some next)) :
    next = owners ++ [account name profile] ∧ ∀ x ∈ owners, x.text "name" ≠ name := by
  simp [edit,hasName] at ok
  split at ok
  · cases ok
  · rename_i fresh
    cases ok
    exact ⟨rfl,by simpa using fresh⟩

theorem sole (name : String) (profile owner : Json) (same : owner.text "name" = name) :
    edit .remove name profile [owner] = .error .last := by simp [edit,hasName,same]

theorem removal {name : String} {profile : Json} {owners next : List Json}
    (ok : edit .remove name profile owners = .ok (some next)) :
    next ≠ [] ∧ next = owners.filter (fun o => !hasName name o) := by
  unfold edit at ok
  simp only [reduceCtorEq,beq_iff_eq,ite_false] at ok
  split at ok
  · split at ok
    · contradiction
    · rename_i nonempty
      cases ok
      exact ⟨by simpa [List.isEmpty_iff] using nonempty,rfl⟩
  · cases ok

theorem remains {name : String} {profile : Json} {owners next : List Json}
    (ok : edit .remove name profile owners = .ok (some next)) (x : Json) :
    x ∈ next ↔ x ∈ owners ∧ x.text "name" ≠ name := by
  rw [(removal ok).2]
  simp [hasName]

theorem nonempty {a : Action} {user : String} {profile : Json} {owners next : List Json}
    (ok : edit a user profile owners = .ok (some next)) :
    next ≠ [] := by
  cases a with
  | add => simp [(addition ok).1]
  | remove => exact (removal ok).1

theorem fields (user : String) (profile : Json) :
    (account user profile).text "name" = user ∧
    (account user profile).get? "email" = profile.get? "email" := by
  unfold account
  cases profile.get? "email" <;> exact ⟨rfl,rfl⟩

theorem names {a : Action} {user name : String} {profile pkg : Json} {u : Update}
    (ok : plan a user name profile pkg = .ok (some u)) :
    u.package = name ∧ pkg.text "_id" = name ∧ profile.text "name" = user ∧
    u.revision = pkg.text "_rev" ∧ validRevision u.revision = true ∧ u.owners ≠ [] := by
  unfold plan at ok
  dsimp only at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  rename_i who
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok
  · contradiction
  · cases ok
  · rename_i owners step
    split at ok <;> try contradiction
    rename_i ident
    split at ok
    · rename_i rev
      cases ok
      simp at ident who
      exact ⟨rfl,ident.1.2,who.2,rfl,rev,nonempty step⟩
    · contradiction

theorem preview (u : Update) : u.submit true = none := by simp [Update.submit]

theorem delivered {u : Update} {dry : Bool} {op : Submit.Change} (ok : u.submit dry = some op) :
    dry = false ∧ op.method = .put ∧ op.data = some u.body.render.toUTF8 ∧
    u.body.get "maintainers" = .arr u.owners ∧ u.body.text "_rev" = u.revision ∧
    u.body.text "_id" = u.package := by
  cases dry <;> simp [Update.submit] at ok
  cases ok
  exact ⟨rfl,rfl,rfl,rfl,rfl,rfl⟩

end Vnpm.Registry.Owner

namespace Vnpm.Runtime.HttpClient

open Registry Http

theorem no_redirect {r : Response} (lo : 300 ≤ r.status) (hi : r.status < 400) :
    (checkedRead r).isOk = false := by simp [checkedRead,lo,hi,Except.isOk,Except.toBool]

theorem private_offline (cl : Client) (req : Request) (off : cl.cfg.flag "offline" = true) :
    cl.direct req = pure (.error (unavailable req.url)) := by
  simp [Client.direct,dispatch,plan,mode,off]

end Vnpm.Runtime.HttpClient

namespace Vnpm.Runtime.AccountCompletion

theorem ambiguous {m : Type → Type} [Monad m] (a b : String) (rest : List String)
    (versions : String → m (List String)) :
    expand (a :: b :: rest) versions = pure (a :: b :: rest) := by rfl

theorem empty {m : Type → Type} [Monad m] (versions : String → m (List String)) :
    expand [] versions = pure [] := by rfl

theorem rejected {m : Type → Type} [Monad m] {name : String} (bad : Package.Name.validOld name = false)
    (versions : String → m (List String)) : expand [name] versions = pure [] := by
  simp [expand,bad]

theorem versions_from_registry (name : String) (versions : String → List String)
    (good : Package.Name.validOld name = true) (present : versions name ≠ []) (text : String) :
    text ∈ Id.run (expand (m := Id) [name] versions) ↔
    ∃ v ∈ versions name, name ++ "@" ++ v = text := by
  simp only [expand,good,Bool.not_true, Bool.false_eq_true,ite_false]
  change text ∈ (if (versions name).isEmpty then [name] else (versions name).map (name ++ "@" ++ ·)) ↔ _
  simp [List.isEmpty_iff,present]

end Vnpm.Runtime.AccountCompletion
