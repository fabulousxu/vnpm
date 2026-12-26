import Vnpm.Api.ArbEdge
import Vnpm.Proofs.Overrides

namespace Vnpm.Api.ArbEdge
open Graph ArbDecision

theorem follow_correct {α β : Type} (t : Tree α β) (key : α → String) (value : β → Json)
    (read : String → Bool) (scalar : ∀ v, follow read (value v) = value v) :
    follow read (t.encode key value) = value (t.run (read ∘ key)) := by
  induction t with
  | leaf v => exact scalar v
  | ask k yes no ih jh =>
    cases h : read (key k) <;> simp [Tree.encode,follow,Tree.run,Function.comp,h,ih,jh]

theorem wire_check (read : String → Bool) :
    follow read (rules.get "check") =
      (satisfaction.run (read ∘ Check.key)).json :=
  follow_correct satisfaction Check.key ResultOfCheck.json read (by intro v; cases v <;> rfl)

theorem wire_error (read : String → Bool) :
    follow read (rules.get "error") = (diagnosis.run read).json :=
  follow_correct diagnosis id Status.json read (by intro v; cases v <;> rfl)

theorem wire_reload (read : String → Bool) :
    follow read (rules.get "reload") = .str (reload.run read) :=
  follow_correct reload id Json.str read (by intro v; rfl)

theorem wire_constructor (read : String → Bool) :
    follow read (rules.get "init") = .str (constructor.run read) :=
  follow_correct constructor id Json.str read (by intro v; rfl)

theorem wire_spec (read : String → Bool) :
    follow read (rules.get "spec") = .str (spec.run read) :=
  follow_correct spec id Json.str read (by intro v; rfl)

theorem wire_probe (read : String → Bool) :
    follow read (rules.get "probe") = label ((probe Overrides.referenceFields).run read) :=
  follow_correct _ id label read (by intro v; cases v <;> rfl)

theorem wire_binding (read : String → Bool) :
    follow read (rules.get "binding") = label (binding.run read) :=
  follow_correct binding id label read (by intro v; cases v <;> rfl)

theorem spec_inspection (read : String → Bool) :
    ("dollar" ∈ spec.trace read ↔
      read "present" = true ∧ read "concrete" = true ∧ read "sameName" = true) ∧
    (spec.run read = "raw" ↔ "dollar" ∉ spec.trace read) := by
  cases first : read "present" <;> cases fixed : read "concrete" <;>
    cases same : read "sameName" <;> cases money : read "dollar" <;>
    simp [spec, requireAll, Tree.run, Tree.trace, first, fixed, same, money]

/-- Each root is exclusive. The local callback must not be touched on a hit. -/
theorem binding_trace (read : String → Bool) :
    let primary := if read "virtual" then "source" else "root"
    binding.trace read = ["virtual", primary] ++ (if read primary then [] else ["local"]) ∧
    binding.run read =
      (if read primary then some primary else if read "local" then some "local" else none) := by
  cases via : read "virtual" <;> cases root : read "root" <;> cases src : read "source" <;>
    simp [binding, Tree.run, Tree.trace, via, root, src]

/-- The JS host retains the last receiver's result without reading again. -/
theorem binding_last (read : String → Bool) (key : String) (success : binding.run read = some key) :
    (binding.trace read).getLast? = some key ∧ read key = true := by
  obtain ⟨trace, result⟩ := binding_trace read
  rw [result] at success
  rw [trace]
  generalize (if read "virtual" = true then "source" else "root") = primary at success ⊢
  cases h : read primary <;> cases c : read "local" <;>
    simp [h, c] at success ⊢ <;> subst key <;> simp [h, c]

theorem probe_priority (read : String → Bool) (left right : List String) (field : String)
    (miss : ∀ k ∈ left, read k = false) (hit : read field = true) :
    let plan := probe (left ++ field :: right)
    plan.trace read = left ++ [field] ∧ plan.run read = some field := by
  induction left with
  | nil => simp [probe, Tree.run, Tree.trace, hit]
  | cons k tail ih =>
    have h := miss k (by simp)
    have p := ih (fun key mem => miss key (by simp [mem]))
    simp [probe] at p
    simp [probe, Tree.run, Tree.trace, h, p]

theorem probe_first {α : Type} (get : String → Option α) (fields : List String) :
    ((probe fields).run (fun k => (get k).isSome)).bind get = fields.findSome? get := by
  induction fields with
  | nil => rfl
  | cons k rest ih =>
    cases hk : get k <;> simp [probe, Tree.run, hk, List.findSome?] at ih ⊢
    exact ih

/-- A manifest with stable string observations uses the same lookup as
    the resolver. Effectful second reads are compared in the JS tests. -/
theorem probe_graph (pkg : Json) (name : String) :
    let get := fun k => (((pkg.get k).get name).string?).filter (!·.isEmpty)
    (follow (fun k => (get k).isSome) (rules.get "probe")).string?.bind get =
      Overrides.reference pkg name := by
  intro get
  rw [wire_probe, Overrides.reference, ← probe_first]
  change (label _).string?.bind get = (_ : Option String).bind get
  cases (probe Overrides.referenceFields).run (fun k => (get k).isSome) <;> rfl

theorem binding_graph {α : Type} (virtual : Bool) (source root current : Option α) :
    let get := fun k : String => if k == "source" then source else if k == "root" then root else current
    let read := fun k : String => if k == "virtual" then virtual else (get k).isSome
    (follow read (rules.get "binding")).string?.bind get =
      ((if virtual then source else root) <|> current) := by
  intro get read
  rw [wire_binding]
  cases virtual <;> cases source <;> cases root <;> cases current <;> rfl

/-- For a matching override on stable strings the wire decision chooses
    exactly the raw, literal or fallible reference result of the solver. -/
theorem spec_effective (d : Dependency) (root pkg : Json) (value : String) :
    let read := fun k : String =>
      if k == "present" then !value.isEmpty else if k == "concrete" then !(value == "*")
      else if k == "sameName" then true else value.startsWith "$"
    let name := (value.drop 1).toString
    let result : Except Graph.Error String := match follow read (rules.get "spec") with
      | .str "raw" => .ok d.rawSpec
      | .str "literal" => .ok value
      | .str "reference" =>
        match Overrides.reference root name <|> Overrides.reference pkg name with
        | some found => .ok found
        | none => .error ⟨"", "Unable to resolve reference " ++ value⟩
      | _ => .error ⟨"", "Invalid specification decision"⟩
    result = Overrides.effective root pkg d value := by
  dsimp only
  rw [wire_spec]
  cases present : value.isEmpty <;> cases star : value == "*" <;> cases ref : value.startsWith "$" <;>
    simp [spec, requireAll, Tree.run, Overrides.effective, present, star, ref] <;>
    first | rfl | (split <;> rename_i h <;> rw [h] <;> rfl)

theorem kind_flags (k : Kind) :
    (rules.get "kinds").get k.label = flags k ∧ k.label ∈ kinds.map Kind.label := by
  cases k <;> exact ⟨rfl,by decide⟩

theorem ordinary (read : Check → Bool) (off : read .overridden = false) :
    satisfied read = (read .sameName && read .attached && read .effective) ∧
      Check.bundled ∉ satisfaction.trace read := by
  cases name : read .sameName <;> cases src : read .attached <;>
    simp [satisfied,satisfaction,Tree.run,Tree.trace,off,name,src]

theorem selective (read : Check → Bool) (onRule : read .overridden = true)
    (outside : read .bundled = false) :
    satisfied read = (read .sameName && read .attached &&
      (read .effective || (read .original && !read .excluded))) := by
  simp [satisfied,satisfaction,Tree.run,onRule,outside]
  grind

theorem bundle (read : Check → Bool) (onRule : read .overridden = true)
    (inside : read .bundled = true) :
    satisfied read = (read .sameName && read .attached && read .original) ∧
      Check.effective ∉ satisfaction.trace read ∧ Check.excluded ∉ satisfaction.trace read := by
  cases name : read .sameName <;> cases src : read .attached <;>
    simp [satisfied,satisfaction,Tree.run,Tree.trace,onRule,inside,name,src]

/-- Connect the live policy to the solver using its three real validators.
    A changed spec is needed for the solver's raw-spec optimization. -/
theorem solver (d : Dependency) (o : Origin) (c : Candidate) (key : String)
    (changed : d.rawSpec ≠ d.spec) :
    let read : Check → Bool
      | .sameName => c.name == d.name
      | .effective => (d.validate o c).valid
      | .original => ({d with spec := d.rawSpec}.validate o c).valid
      | .excluded => ({d with spec := key}.validate o c).valid
      | .bundled => false
      | _ => true
    satisfied read = (d.constrained o c (some key) false).valid := by
  intro read
  rw [selective read rfl rfl]
  apply Bool.eq_iff_iff.mpr
  rw [Dependency.qualified_iff _ _ _ _ changed]
  by_cases name : c.name = d.name
  · simp [read,name]
  · simp [read,name,Dependency.validate]

theorem absent (d : Dependency) (top localChild : Bool) :
    let read := fun key : String => key == "optional" && d.kind.isOptional
    (diagnosis.run read).problem? = d.problem top localChild none ∧
      diagnosis.trace read = ["present","optional"] := by
  cases h : d.kind.isOptional <;>
    simp [diagnosis,Tree.run,Tree.trace,Status.problem?,Dependency.problem,h]

theorem present (d : Dependency) (top localChild valid conflict : Bool) :
    let localPeer := d.kind.isPeer && localChild && !top
    let read := fun k : String => k == "present" || (k == "localPeer" && localPeer) ||
      (k == "valid" && valid) || (k == "conflict" && conflict)
    (diagnosis.run read).problem? = d.problem top localChild (some ⟨valid && !conflict,[]⟩) := by
  dsimp only
  cases h : d.kind.isPeer && localChild && !top <;> cases valid <;> cases conflict <;>
    simp [diagnosis,Tree.run,Status.problem?,Dependency.problem,h]

theorem propagate_iff (read : String → Bool) :
    reload.run read = "propagate" ↔
      read "changed" = false ∧ read "hard" = false ∧ read "propagate" = true := by
  cases a : read "changed" <;> cases b : read "hard" <;> cases c : read "propagate" <;>
    simp [reload,Tree.run,a,b,c]

theorem init_iff (read : String → Bool) :
    constructor.run read = "" ↔
      ∀ k ∈ ["spec","type","workspace","name","from","accept"], read k = true := by
  simp [constructor,Tree.run]
  grind

end Vnpm.Api.ArbEdge
