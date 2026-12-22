import Vnpm.Api.ArbSelectors

namespace Vnpm.Api.ArbSelectors
open Package.Extensions

theorem key_agrees (key : String) (part : String × Option String) :
    readKey key = .ok part ↔ parseSelector key = .ok part := by
  unfold readKey
  cases parseSelector key <;> simp [Except.mapError]

theorem cli_issue (raw : Option Json) (issue : Issue) (failed : readTable raw = .error issue) :
    compile raw = .error issue.cause := by
  simp [compile, failed, Except.mapError]

theorem cli_success (raw : Option Json) (table : Table) :
    compile raw = .ok table ↔ readTable raw = .ok table := by
  unfold compile
  cases readTable raw <;> simp [Except.mapError]

theorem rule_valid (entry : String × Json) (r : Rule) (ok : readRule entry = .ok r) :
    (r.key,r.ext) = entry ∧ parseSelector r.key = .ok (r.name,r.range) ∧
    validate r.key r.ext = .ok () := by
  cases h : readKey entry.1 with
  | error => simp [readRule,h,Bind.bind,Except.bind] at ok
  | ok parts =>
    obtain ⟨name,range⟩ := parts
    cases hi : inspect entry.1 entry.2 with
    | error => simp [readRule,h,hi,Bind.bind,Except.bind] at ok
    | ok =>
      simp [readRule,h,hi,Bind.bind,Except.bind,pure,Except.pure] at ok
      subst r
      exact ⟨rfl, (key_agrees _ _).mp h, by simp [validate,hi,Except.mapError]⟩

theorem read_all (entries : Json.Fields) (rules : List Rule)
    (ok : entries.mapM readRule = .ok rules) :
    rules.map (fun r => (r.key,r.ext)) = entries ∧
    ∀ r ∈ rules, parseSelector r.key = .ok (r.name,r.range) ∧ validate r.key r.ext = .ok () := by
  induction entries generalizing rules with
  | nil =>
    simp [pure,Except.pure] at ok
    subst rules
    simp
  | cons e rest ih =>
    rw [List.mapM_cons] at ok
    cases h : readRule e with
    | error => simp [h,Bind.bind,Except.bind] at ok
    | ok first =>
      cases ht : rest.mapM readRule with
      | error => simp [h,ht,Bind.bind,Except.bind] at ok
      | ok tail =>
        simp [h,ht,Bind.bind,Except.bind,pure,Except.pure] at ok
        subst rules
        obtain ⟨pair,valid⟩ := rule_valid _ _ h
        obtain ⟨mapped,members⟩ := ih _ ht
        constructor
        · simp [pair,mapped]
        · intro r hr
          rcases List.mem_cons.mp hr with rfl | other
          · exact valid
          · exact members r other

theorem table_preserves (entries : Json.Fields) (table : Table)
    (ok : readTable (some (.obj entries)) = .ok table) :
    table.raw = some (.obj entries) ∧ table.rules.map (fun r => (r.key,r.ext)) = entries ∧
    ∀ r ∈ table.rules, parseSelector r.key = .ok (r.name,r.range) ∧ validate r.key r.ext = .ok () := by
  cases h : entries.mapM readRule with
  | error => simp [readTable,object,Json.fields,h,Bind.bind,Except.bind] at ok
  | ok rs =>
    simp [readTable,object,Json.fields,h,Bind.bind,Except.bind,pure,Except.pure] at ok
    subst table
    exact ⟨rfl, read_all _ _ h⟩

theorem unrestricted (v : Json) : ranges .null v = true := by
  cases v <;> rfl

theorem requires_semver (spec v : String) (hit : ranges (.str spec) (.str v) = true) :
    ∃ r version, SemVer.Range.parse spec true = some r ∧
      SemVer.parse v r.loose = some version ∧ r.test version = true := by
  cases h : SemVer.Range.parse spec true with
  | none => simp [ranges, Rule.accepts,h] at hit
  | some r =>
    cases hv : SemVer.parse v r.loose with
    | none => simp [ranges,Rule.accepts,h,SemVer.Range.satisfies,hv] at hit
    | some ver =>
      exact ⟨r, ver, rfl, hv, by simpa [ranges,Rule.accepts,h,SemVer.Range.satisfies,hv] using hit⟩

end Vnpm.Api.ArbSelectors
