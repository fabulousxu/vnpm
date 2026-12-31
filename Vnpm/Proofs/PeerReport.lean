import Vnpm.Runtime.Reify

namespace Vnpm.Graph.PeerReport

theorem registeredAt_perm (positions : Map Nat) (t : Tree) (loc : String) (rows : List Edge) :
    (registeredAt positions t loc rows).Perm rows := List.mergeSort_perm _ _

theorem registered_perm (t : Tree) (loc : String) (rows : List Edge) :
    (registered t loc rows).Perm rows := registeredAt_perm _ _ _ _

theorem later_registration (t : Tree) (positions : Map Nat) (target : Nat) (e : Edge)
    (i : Nat) (known : positions[e.src]? = some i) (later : target < i) :
    registration t positions target e = [1, i] := by
  simp [registration, known, Nat.le_of_lt later]

theorem reasons_iff (tree : Tree) (loc : String) (e : Edge) :
    e ∈ reasons tree loc none ↔ e ∈ tree.edgesIn loc ∧ (e.problem = none ∨ e.src = "") := by
  simp [reasons, (registered_perm _ _ _).mem_iff, Explain.retained, String.isEmpty_iff]

theorem explicit_only (tree : Tree) (loc : String) (via e : Edge) :
    e ∈ reasons tree loc (some via) ↔ e = via := by
  simp [reasons]

theorem limit_positive (depth : Nat) : 0 < limit (depth + 1) ∧ limit (depth + 1) ≤ depth + 1 := by
  unfold limit
  omega

theorem overflow_iff (tree : Tree) (loc : String) (via : Option Edge) (depth : Nat) :
    summary tree ((reasons tree loc via).drop (limit depth)) = "" ↔
      (reasons tree loc via).length ≤ limit depth := by
  have empty_iff (xs : List Edge) : summary tree xs = "" ↔ xs = [] := by
    cases xs <;> simp [summary, summaryNames, String.append_eq_empty_iff]
  rw [empty_iff, ← List.length_eq_zero_iff, List.length_drop, Nat.sub_eq_zero_iff_le]

theorem abbreviation_length (size : Nat) (names : List String) :
    (abbreviateFrom size names).length ≤ names.length := by
  induction names generalizing size with
  | nil => simp [abbreviateFrom]
  | cons name rest ih =>
    rw [abbreviateFrom]
    dsimp only
    split
    · simp
    · simpa using ih (size + Utf16.length name)

theorem short_unchanged (size : Nat) (names : List String)
    (small : size + (names.map Utf16.length).sum < 50) :
    abbreviateFrom size names = names := by
  induction names generalizing size with
  | nil => rfl
  | cons name rest ih =>
    simp only [List.map_cons, List.sum_cons] at small
    have below : size + Utf16.length name < 50 := by omega
    simp [abbreviateFrom, Nat.not_le.mpr below, ih (size + Utf16.length name) (by omega)]

theorem boundary (size : Nat) (name next : String) (rest : List String)
    (full : 50 ≤ size + Utf16.length name) :
    abbreviateFrom size (name :: next :: rest) = ["..."] ∧ abbreviateFrom size [name] = [name] := by
  simp [abbreviateFrom, full]

end Vnpm.Graph.PeerReport

namespace Vnpm.CLI

open Graph.PeerReport

theorem PeerReport.nested_header (cfg : Config.Layers) (r : Report) (n : Json)
    (nested : r.nestedCurrent = some n) :
    PeerReport.warning cfg r = PeerReport.warningHeader cfg "overriding peer dependency" := by
  simp [PeerReport.warning, nested]

/-- On a back edge, even a failing recursive call cannot affect the output. -/
theorem Explain.revisit {m : Type → Type} [Monad m] (edge : Json) (color : Bool)
    (seen : List String) (left right : Json → List String → m String)
    (back : Explain.originId (edge.get "from") ∈ seen) :
    Explain.renderEdge edge color seen left = Explain.renderEdge edge color seen right := by
  simp [Explain.renderEdge, back]

theorem PeerReport.visible_count (n : Json) (depth : Nat) :
    (PeerReport.visibleRows n depth).1.length =
      min (limit depth) (n.get "dependents").items.length := by
  simp [PeerReport.visibleRows]

/-- A graph that already fitted the visibility budget keeps all its
    captured rows, including any summary of the omitted names. -/
theorem PeerReport.preserve_capture (n : Json) (depth : Nat)
    (fits : (n.get "dependents").items.length ≤ limit depth) :
    PeerReport.visibleRows n depth = ((n.get "dependents").items, n.text "more") := by
  simp [PeerReport.visibleRows, List.drop_eq_nil_of_le fits, List.take_of_length_le fits]

end Vnpm.CLI

namespace Vnpm.Runtime.Reify

open Vnpm.Resolver

theorem warnings_append (cfg : Config.Layers) (left right : List Place.Conflict) :
    peerWarnings cfg (left ++ right) = peerWarnings cfg left ++ peerWarnings cfg right := by
  simp [peerWarnings, String.join_append]

theorem quiet_warnings (cfg : Config.Layers) (warnings : List Place.Conflict)
    (level : cfg.string "loglevel" = "silent" ∨ cfg.string "loglevel" = "error") :
    peerWarnings cfg warnings = "" := by
  have muted (text : String) : CLI.logLines cfg "warn" text = "" := by
    rcases level with h | h <;> simp [CLI.logLines, CLI.displayLevel, h]
  induction warnings with
  | nil => rfl
  | cons c cs ih =>
    change peerWarnings cfg ([c] ++ cs) = ""
    rw [warnings_append, ih]
    simp [peerWarnings, CLI.PeerReport.warning, CLI.PeerReport.warningWith, CLI.PeerReport.warningHeader, muted]

end Vnpm.Runtime.Reify
