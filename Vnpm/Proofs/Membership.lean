import Vnpm.Registry.Membership

namespace Vnpm.Registry.Membership

theorem role_roundtrip (r : Role) : Role.parse r.text = some r := by cases r <;> rfl

theorem allowed_role {s : String} {r : Role} (ok : Role.parse s = some r) :
    s = r.text ∨ (s = "" ∧ r = .developer) := by
  unfold Role.parse at ok
  split at ok <;> cases ok <;> simp [Role.text]

theorem default_role (s : String) :
    Role.parse s = some .developer ↔ s = "" ∨ s = "developer" := by
  constructor
  · intro ok
    simpa [Role.text,or_comm] using allowed_role ok
  · rintro (rfl|rfl) <;> rfl

theorem list_read {m : Type → Type} [Monad m] (u : String) (dry : Bool) (read : Unit → m Json)
    (write : Submit.Change → m Json) :
    (Org.list u).execute dry read write = (do return some (← read ())) := by rfl

theorem preview {m : Type → Type} [Monad m] (op : Org) (read : Unit → m Json)
    (write : Submit.Change → m Json) (mutation : op.change.isSome = true) :
    op.execute true read write = pure none := by
  cases op <;> simp [Org.change] at mutation <;> rfl

theorem set_role {m : Type → Type} [Monad m] (user : String) (r : Role) (read : Unit → m Json)
    (write : Submit.Change → m Json) :
    (Org.add user r).execute false read write =
      (do return some (← write (Submit.json .put (.obj [("user",.str (strip user)),("role",.str r.text)])))) := by
  rfl

theorem remove_first {m : Type → Type} [Monad m] (user : String) (read : Unit → m Json)
    (write : Submit.Change → m Json) :
    (Org.remove user).execute false read write =
      (do let _ ← write (Submit.json .delete (.obj [("user",.str (strip user))]))
          return some (← read ())) := by
  rfl

theorem selected {rows : Json.Fields} {name : String} (nonempty : name ≠ "") (k : String) (v : Json) :
    (k,v) ∈ filtered rows name ↔ k = name ∧ rows.lookup name = some v ∧ Package.Update.truthy v = true := by
  simp [filtered,nonempty]
  cases h : rows.lookup name with
  | none => simp
  | some value =>
    by_cases eq : value = v
    · subst value
      cases ht : Package.Update.truthy v <;> simp [Option.filter,ht]
    · cases ht : Package.Update.truthy value <;> simp [Option.filter,ht,eq,Ne.symm eq]

theorem safe_target {op : Team} {e : Entity} {user p : String} {dry : Bool} {c : Submit.Change}
    (ok : op.plan e user dry = some (p,c)) :
    dry = false ∧ resource e.org = true ∧ resource e.team = true ∧ op.request e user = (p,c) := by
  simp [Team.plan,Entity.safe] at ok
  exact ⟨ok.1.1,ok.1.2.1,ok.1.2.2,ok.2⟩

theorem member_body (e : Entity) (user : String) (op : Team) (member : op.members = true) :
    (op.request e user).1 = e.path ++ "/user" ∧
    (op.request e user).2.data = some (Json.obj [("user",.str user)]).render.toUTF8 := by
  cases op <;> simp [Team.members] at member <;> exact ⟨rfl,rfl⟩

theorem destruction (e : Entity) (user : String) :
    (Team.destroy.request e user).1 = e.path ∧ (Team.destroy.request e user).2.method = .delete ∧
    (Team.destroy.request e user).2.data = none := by exact ⟨rfl,rfl,rfl⟩

theorem team_preview (op : Team) (e : Entity) (user : String) : op.plan e user true = none := by
  simp [Team.plan]

theorem sorted_values (rows : List Json) :
    (values (.arr rows)).Perm (rows.filter (· != .null)) := List.mergeSort_perm ..

end Vnpm.Registry.Membership
