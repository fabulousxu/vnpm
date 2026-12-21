import Vnpm.Api.Membership

namespace Vnpm.Api

theorem bound_success {α β : Type} (input : Except Error α) (f : α → Except Error β) (v : β) :
    (input >>= f) = .ok v ↔ ∃ a, input = .ok a ∧ f a = .ok v := by
  cases input <;> simp [bind,Except.bind]

namespace Request

theorem segment_ok (s : String) (u : Unit) :
    segment s = .ok u ↔ s ≠ "." ∧ s ≠ ".." := by
  cases u
  simp [segment]

end Request

namespace Membership

open Registry.Membership Request

theorem expect_ok (a : Arg) (index : Nat) (what : String) (kinds : List String) (u : Unit) :
    expect a index what kinds = .ok u ↔ a.tag ≠ "badObject" ∧ a.label ∈ kinds := by
  cases u
  simp [expect]
  split <;> simp_all

theorem string_ok (a : Arg) (idx : Nat) (both : Bool) (s : String) :
    string a idx both = .ok s ↔ a.tag = "string" ∧ a.text = s := by
  simp [string,bound_success,expect_ok,Arg.label,pure,Except.pure]
  split <;> simp_all

theorem entity_safe (arg opts : Arg) (e : Entity) (ok : entity arg opts = .ok e) :
    (e.org ≠ "." ∧ e.org ≠ "..") ∧ (e.team ≠ "." ∧ e.team ≠ "..") := by
  simp only [entity,bound_success,segment_ok,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨pair,_,org,_,team,_,_,_,_,a,_,b,rfl⟩ := ok
  exact ⟨a,b⟩

theorem org_set (org user role opts : Arg) (empty : Bool) (p : Plan)
    (ok : orgSet org user role opts empty = .ok p) :
    p.path = Org.path org.text ∧ p.method = some .put ∧
    p.options = (if role.objectLike && empty then 2 else 3) ∧
    (strip org.text ≠ "." ∧ strip org.text ≠ "..") ∧
    p.body = [("user",.literal (.str (strip user.text))),
      ("role",if role.objectLike && empty then .missing else .argument 2)] := by
  simp only [orgSet,bound_success,string_ok,segment_ok,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨_,⟨_,rfl⟩,_,⟨_,rfl⟩,_,_,_,_,_,safe,rfl⟩ := ok
  exact ⟨rfl,rfl,rfl,safe,rfl⟩

theorem org_remove (org user opts : Arg) (p : Plan)
    (ok : orgRemove org user opts = .ok p) :
    p.path = Org.path org.text ∧ p.method = some .delete ∧ p.reply = .ignore ∧
      p.body = [("user",.literal (.str (strip user.text)))] ∧
      strip org.text ≠ "." ∧ strip org.text ≠ ".." := by
  simp only [orgRemove,bound_success,string_ok,segment_ok,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨_,⟨_,rfl⟩,_,⟨_,rfl⟩,_,_,_,safe,rfl⟩ := ok
  exact ⟨rfl,rfl,rfl,rfl,safe⟩

theorem org_list (org opts : Arg) (p : Plan) (ok : orgList org opts = .ok p) :
    p.path = Org.path org.text ∧ p.method = none ∧ p.body = [] ∧ p.reply = .pairs ∧
      strip org.text ≠ "." ∧ strip org.text ≠ ".." := by
  simp only [orgList,bound_success,string_ok,segment_ok,pure,Except.pure,Except.ok.injEq] at ok
  obtain ⟨_,⟨_,rfl⟩,_,_,_,safe,rfl⟩ := ok
  exact ⟨rfl,rfl,rfl,rfl,safe⟩

theorem team_endpoint (op : Team) (e : Entity) (user : String) :
    (teamChange op e).path = (op.request e user).1 ∧
      (teamChange op e).method = some (op.request e user).2.method ∧
      (teamChange op e).scope = some e.org := by
  cases op <;> exact ⟨rfl,rfl,rfl⟩

theorem team_delete (op : Team) (e : Entity) :
    (teamChange op e).reply = .ignore ↔ (teamChange op e).method = some .delete := by
  cases op <;> simp [teamChange,Team.request,Registry.Submit.json]

theorem member_argument (op : Team) (e : Entity) (member : op.members = true) :
    (teamChange op e).body = [("user",.argument 0)] ∧ (teamChange op e).options = 2 := by
  cases op <;> first | exact ⟨rfl,rfl⟩ | contradiction

theorem listing_query (path : String) :
    (teamList path).query = some (.obj [("format",.str "cli")]) ∧
      (teamList path).reply = .items ∧ (teamList path).method = none := by
  exact ⟨rfl,rfl,rfl⟩

end Membership
end Vnpm.Api
