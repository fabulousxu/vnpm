import Vnpm.Config.CI

namespace Vnpm.Config.CI

theorem opted_out (env : Environment) (off : env.lookup "CI" = some "false") :
    vendor env = none ∧ agent env = "" ∧ github env = false ∧ gitlab env = false ∧ circle env = false := by
  have e : enabled env = false := by simp [enabled,off]
  have v : vendor env = none := by simp [vendor,e]
  simp [agent,v,github,gitlab,circle,e]

theorem matched {env : Environment} {name : String} (ok : vendor env = some name) :
    enabled env = true ∧ ∃ rule, (name,rule) ∈ vendors ∧ matchesEnv env rule = true := by
  unfold vendor at ok
  split at ok
  · rename_i active
    cases h : vendors.reverse.find? (fun v => matchesEnv env v.2) with
    | none => simp [h] at ok
    | some v =>
      obtain ⟨key,rule⟩ := v
      rw [h] at ok
      cases ok
      exact ⟨active,rule,List.mem_reverse.mp (List.mem_of_find?_eq_some h),
        List.find?_some (p := fun v : String × Predicate => matchesEnv env v.2) h⟩
  · contradiction

theorem priority (env : Environment) (name : String) (rule : Predicate)
    (before after : List (String × Predicate)) (on : enabled env = true)
    (parts : vendors = before ++ (name,rule) :: after)
    (hit : matchesEnv env rule = true)
    (last : ∀ v ∈ after, matchesEnv env v.2 ≠ true) :
    vendor env = some name := by
  have ignored : after.reverse.find? (fun v => matchesEnv env v.2) = none :=
    List.find?_eq_none.mpr fun v h => last v (List.mem_reverse.mp h)
  simp [vendor,on,parts,List.reverse_append,List.find?_append,ignored,hit]

theorem unidentified (env : Environment) (unknown : ∀ v ∈ vendors, matchesEnv env v.2 ≠ true) :
    agent env = "" := by
  have nop : vendors.reverse.find? (fun v => matchesEnv env v.2) = none :=
    List.find?_eq_none.mpr fun v h => unknown v (List.mem_reverse.mp h)
  have v : vendor env = none := by simp [vendor,nop]
  simp [agent,v]

theorem empty_serverName_iff (host runner : String) :
    serverName host runner = "" ↔ host = "" := by
  unfold serverName
  split
  · rename_i empty
    simpa using empty
  · rename_i nonempty
    have ne : host ≠ "" := by simpa using nonempty
    split
    · split <;> simp [ne]
    · split <;> simp [ne]

theorem server_absent_iff (raw runner : String) :
    server raw runner = "" ↔ ∀ href, Url.option (JS.trim raw) = some href →
      serializedHost href = "" := by
  have empty (s : String) : s.toLower = "" ↔ s = "" := by
    rw [← String.toList_inj, String.toLower, String.toList_map]
    simp
  cases h : Url.option (JS.trim raw) <;> simp [server, h, empty_serverName_iff, empty]

theorem no_authority (raw runner href : String)
    (valid : Url.option (JS.trim raw) = some href)
    (opaquePath : ((Url.cut href ':').2.getD "").startsWith "//" = false) :
    server raw runner = "" := by
  apply (server_absent_iff _ _).mpr
  intro target eq
  rw [valid] at eq
  cases eq
  simp only [serializedHost, opaquePath, Bool.not_false, ↓reduceIte]

theorem hosted_iff (host runner : String) :
    serverName host runner = "dotcom-hosted" ↔ host = "github.com" ∧ runner = "github-hosted" := by
  unfold serverName
  split
  · rename_i empty
    have eq : host = "" := by simpa using empty
    simp [eq]
  · split
    · rename_i github
      have eq : host = "github.com" := by simpa using github
      split <;> simp_all
    · rename_i other
      have ne : host ≠ "github.com" := by simpa using other
      split <;> simp [ne]

theorem server_hosted_iff (raw runner : String) :
    server raw runner = "dotcom-hosted" ↔
      ∃ href, Url.option (JS.trim raw) = some href ∧
        (serializedHost href).toLower = "github.com" ∧ JS.trim runner = "github-hosted" := by
  cases h : Url.option (JS.trim raw) <;> simp [server, h, hosted_iff]

theorem agent_github_hosted {env : Environment} {name href : String}
    (named : vendor env = some name) (enabledActions : github env = true)
    (parsed : Url.option (JS.trim ((env.lookup "GITHUB_SERVER_URL").getD "")) = some href)
    (host : (serializedHost href).toLower = "github.com")
    (runner : JS.trim ((env.lookup "RUNNER_ENVIRONMENT").getD "") = "github-hosted") :
    agent env = "ci/" ++ name ++ "/dotcom-hosted" := by
  have sub := (server_hosted_iff _ _).mpr ⟨href, parsed, host, runner⟩
  simp [agent, named, enabledActions, sub]

/-- A finite check of rule shapes lets us prove the optimized decision for
    arbitrary environments without assuming that every rule is a single key. -/
def covered : Predicate → Bool
  | .every keys => keys.any (generalMarkers.contains ·)
  | .equals key value => generalMarkers.contains key && !value.isEmpty
  | .includes key text => key == "NODE" && text == "/app/.heroku/node/bin/node"
  | _ => true

def nodeRule : Predicate → Bool
  | .includes key text => key == "NODE" && text == "/app/.heroku/node/bin/node"
  | _ => false

theorem vendor_table :
    vendors.all (fun v => !v.1.isEmpty && covered v.2) = true ∧
    vendors.any (fun v => nodeRule v.2) = true := by decide

theorem vendor_named {env : Environment} {name : String} (hit : vendor env = some name) :
    name ≠ "" := by
  obtain ⟨_, rule, member, _⟩ := matched hit
  have info := List.all_eq_true.mp vendor_table.1 (name,rule) member
  simp at info
  exact info.1

theorem vendor_iff {env : Environment} (on : enabled env = true) :
    (vendor env).isSome = true ↔ ∃ v ∈ vendors, matchesEnv env v.2 = true := by
  rw [vendor, ite_eq_left on, Option.isSome_map, ← Option.ne_none_iff_isSome]
  constructor
  · intro found
    apply Classical.byContradiction
    intro failed
    apply found
    apply List.find?_eq_none.mpr
    intro v h
    simpa using (show matchesEnv env v.2 ≠ true from fun hit =>
      failed ⟨v, List.mem_reverse.mp h, hit⟩)
  · rintro ⟨v, h, hit⟩ missing
    have bad := List.find?_eq_none.mp missing v (List.mem_reverse.mpr h)
    simp [hit] at bad

theorem simple_hit {env : Environment} {rule : Predicate} {key : String}
    (member : key ∈ simpleMarkers rule) (hit : present env key = true) :
    matchesEnv env rule = true := by
  cases rule <;> simp only [simpleMarkers, List.mem_singleton, List.not_mem_nil] at member
  · subst key
    exact hit
  · exact List.any_eq_true.mpr ⟨key, member, hit⟩

theorem node_hit {env : Environment}
    (node : (env.lookup "NODE").any (·.contains "/app/.heroku/node/bin/node") = true) :
    ∃ v ∈ vendors, matchesEnv env v.2 = true := by
  obtain ⟨⟨name,rule⟩, member, shape⟩ := List.any_eq_true.mp vendor_table.2
  refine ⟨(name,rule), member, ?_⟩
  cases rule <;> simp [nodeRule] at shape
  rcases shape with ⟨rfl, rfl⟩
  exact node

theorem matched_marker {env : Environment} {name : String} {rule : Predicate}
    (member : (name,rule) ∈ vendors) (hit : matchesEnv env rule = true) :
    (env.lookup "NODE").any (·.contains "/app/.heroku/node/bin/node") = true ∨
      ∃ key ∈ markers, present env key = true := by
  have table := List.all_eq_true.mp vendor_table.1 (name,rule) member
  have fast (key : String) (mem : key ∈ simpleMarkers rule) : key ∈ markers :=
    List.mem_append_right _ (List.mem_flatMap.mpr ⟨(name,rule), member, mem⟩)
  cases rule with
  | present key => exact .inr ⟨key, fast key (by simp [simpleMarkers]), hit⟩
  | either keys =>
    obtain ⟨key, h, p⟩ := List.any_eq_true.mp (show keys.any (present env) = true from hit)
    exact .inr ⟨key, fast key h, p⟩
  | every keys =>
    simp only [covered, Bool.and_eq_true, List.any_eq_true, List.contains_iff_mem] at table
    obtain ⟨key, h, common⟩ := table.2
    have all : keys.all (present env) = true := hit
    exact .inr ⟨key, List.mem_append_left _ common, List.all_eq_true.mp all key h⟩
  | equals key value =>
    simp [covered] at table
    simp [matchesEnv] at hit
    exact .inr ⟨key, List.mem_append_left _ table.2.1, by simp [present, hit, table.2.2]⟩
  | includes key text =>
    simp [covered] at table
    rcases table.2 with ⟨rfl,rfl⟩
    exact .inl hit

/-- The actual short-circuit decision agrees with the nine general
    variables or a nonempty name returned by the complete vendor scan. -/
theorem detect_iff (env : Environment) :
    detect env = true ↔ enabled env = true ∧
      ((∃ key ∈ generalMarkers, present env key = true) ∨
        ∃ name, vendor env = some name ∧ name ≠ "") := by
  change (enabled env && (_ || markers.any (present env))) = true ↔ _
  rw [Bool.and_eq_true, Bool.or_eq_true, List.any_eq_true]
  apply and_congr_right
  intro on
  have named (found : ∃ v ∈ vendors, matchesEnv env v.2 = true) :
      ∃ name, vendor env = some name ∧ name ≠ "" := by
    obtain ⟨name, h⟩ := Option.isSome_iff_exists.mp ((vendor_iff on).mpr found)
    exact ⟨name, h, vendor_named h⟩
  constructor
  · rintro (node | ⟨key, member, hit⟩)
    · exact .inr (named (node_hit node))
    · rcases List.mem_append.mp member with general | extra
      · exact .inl ⟨key, general, hit⟩
      · obtain ⟨v, mem, simple⟩ := List.mem_flatMap.mp extra
        exact .inr (named ⟨v, mem, simple_hit simple hit⟩)
  · rintro (⟨key, general, hit⟩ | ⟨name, found, _⟩)
    · exact .inr ⟨key, List.mem_append_left _ general, hit⟩
    · obtain ⟨_, rule, mem, hit⟩ := matched found
      exact matched_marker mem hit

theorem detected_vendor {env : Environment} {name : String}
    (named : vendor env = some name) : detect env = true :=
  (detect_iff env).mpr ⟨(matched named).1, .inr ⟨name, named, vendor_named named⟩⟩

end Vnpm.Config.CI
