import Vnpm.Registry.Profile

namespace Vnpm.Registry.Profile

theorem interactive {args : List String} (p : parse args = .ok .password) :
    (args.headD "").toLower.trimAscii.toString = "password" ∧ args.tail = [] := by
  unfold parse at p
  dsimp only at p
  repeat' first | split at p | cases p
  simp_all

theorem editable {args : List String} {key value : String} (p : parse args = .ok (.field key value)) :
    key ∈ writable ∧ key ≠ "password" ∧ args.tail ≠ [] ∧
    value = String.intercalate " " args.tail := by
  unfold parse at p
  dsimp only at p
  repeat' first | split at p | cases p
  simp_all

theorem confirmed {old new check : String} {op : Update}
    (ok : changePassword old new check = some op) :
    old ≠ "" ∧ new ≠ "" ∧ new = check ∧ op.key = "password" ∧
    op.value = .obj [("old",.str old),("new",.str new)] ∧ op.secrets = [old,new] := by
  simp [changePassword] at ok
  obtain ⟨⟨⟨a,b⟩,c⟩,rfl⟩ := ok
  exact ⟨a,b,c,rfl,rfl,rfl⟩

theorem change (old : Json) (op : Update) : field old op op.key = some (normalize op.value) := by
  simp [field]

theorem preserved (old : Json) (op : Update) (key : String)
    (unchanged : key ≠ op.key) (publicKey : key ≠ "password") :
    field old op key = (old.get? key).map normalize := by
  simp [field,unchanged,publicKey]

theorem body_member (old : Json) (op : Update) (key : String) (v : Json) :
    (key,v) ∈ (body old op).fields ↔ key ∈ writable ∧ field old op key = some v := by
  simp [body,Json.fields,List.mem_filterMap]

theorem no_password_replay (old : Json) (op : Update) (other : op.key ≠ "password") (v : Json) :
    ("password",v) ∉ (body old op).fields := by
  simp [body_member,field,Ne.symm other]

theorem sends_edit (old : Json) (op : Update) (allowed : op.key ∈ writable) :
    (op.key,normalize op.value) ∈ (body old op).fields := by
  exact (body_member ..).mpr ⟨allowed,change ..⟩

theorem no_password_echo (reply : Json) (v : Json) (out : shown "password" reply = some v) :
    v = .null := by
  simp [shown] at out
  split at out <;> simp_all

theorem output (info : Json) (k : String) (v : Json) (out : (k,v) ∈ (visible info).fields) :
    protectedField k = false := by
  cases info <;> simp only [visible,Json.fields,List.mem_filterMap,List.not_mem_nil] at out
  all_goals try contradiction
  obtain ⟨⟨key,t⟩,_,h⟩ := out
  dsimp only at h
  split at h
  · contradiction
  · rename_i good
    have safe : protectedField key = false := by simp at good; exact good.1
    suffices key = k by rwa [← this]
    split at h
    · split at h <;> try split at h
      all_goals simp_all
    · simp_all

theorem blocked {m : Type → Type} [Monad m] (dry offline : Bool) (prepare : Unit → m Update)
    (get : Unit → m Json) (send : Json → List String → m Json)
    (stop : dry = true ∨ offline = true) : applyChange dry offline prepare get send = pure none := by
  rcases stop with h|h <;> simp [applyChange,h]

theorem submitted {m : Type → Type} [Monad m] [LawfulMonad m] (op : Update) (old : Json)
    (send : Json → List String → m Json) :
    applyChange false false (fun _ => pure op) (fun _ => pure old) send =
      (do let reply ← send (body old op) op.secrets
          pure (some (op.key,reply))) := by
  simp [applyChange]

end Vnpm.Registry.Profile
