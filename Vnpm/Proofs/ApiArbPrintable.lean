import Vnpm.Api.ArbPrintable
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbPrintable
open ArbDecision Arborist.Printable

theorem fields_unique : (fields.map Field.output).Nodup := by decide

theorem expansion_order :
    ((fields.filter (fun f => f.op == .fsChildren || f.op == .children)).map Field.output) =
      ["fsChildren","children"] := by decide

theorem kind_program (read : String → Bool) :
    follow read (rules.get "kind") = .str (if read "link" then "link"
      else if read "virtual" then "virtual" else "ordinary") := by
  change follow read (nodeKind.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [nodeKind,Tree.run]

theorem link_short_circuit (read : String → Bool) (link : read "link" = true) :
    nodeKind.trace read = ["link"] := by
  simp [nodeKind,Tree.trace,link]

theorem mixed_trim (flags : Graph.Flags) :
    let read := fun (k : String) =>
      if k == "dev" then flags.dev else if k == "optional" then flags.optional else flags.devOptional
    follow read (rules.get "mixed") = .bool flags.trim.devOptional := by
  intro read
  change follow read (mixed.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases dev : flags.dev <;> cases opt : flags.optional <;> cases both : flags.devOptional <;>
    simp [mixed,Tree.run,read,Graph.Flags.trim,dev,opt,both]

theorem incoming (e : EdgeText) (dest change : Option String) :
    EdgeText.render {e with dest, change} false = e.render false := by
  simp [EdgeText.render]

theorem outgoing (e : EdgeText) (src : Option String) :
    EdgeText.render {e with src} true = e.render true := by
  simp [EdgeText.render]

theorem empty_source (e : EdgeText) (h : e.src = none) :
    ∃ rest, e.render false = "{ \"\" " ++ e.kind ++ rest := by
  simp [EdgeText.render,h,String.append_assoc]

theorem conflict_tail (e : EdgeText) (out : Bool) (h : e.peerConflicted = true) :
    ∃ start, e.render out = start ++ " peerConflicted }" := by
  unfold EdgeText.render
  simp only [h, ite_true]
  rw [String.append_assoc]
  exact ⟨_,rfl⟩

def opt : Option String → Json
  | none => .null
  | some s => .str s

theorem nullable_roundtrip (v : Option String) : nullable (opt v) = .ok v := by
  cases v <;> rfl

theorem wire_edge (e : EdgeText) (out : Bool) :
    plan (.arr [.bool out,.str e.kind,.str e.name,.str e.spec,opt e.src,opt e.change,opt e.dest,
      opt e.error,.bool e.peerConflicted]) = .ok (.str (e.render out)) := by
  simp [plan,nullable_roundtrip,bind,Except.bind,pure,Except.pure]

theorem invalid_source (out conflicted : Bool) (kind name spec : String) (a b c : Json) :
    plan (.arr [.bool out,.str kind,.str name,.str spec,.bool false,a,b,c,.bool conflicted]) =
      .error invalid := by rfl

end Vnpm.Api.ArbPrintable
