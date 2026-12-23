import Vnpm.Api.ArbBinLinks
import Vnpm.Proofs.ApiArbNodeBins
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.BinLinks

namespace Vnpm.Api.ArbBinLinks
open ArbDecision Install.BinLinks

theorem skip_local (read : String → Bool) :
    follow read (rules.get "skip") = .bool (read "top" && !read "global") :=
  ArbNodeBins.no_top_local read

theorem wire_replace (read : String → Bool) :
    follow read (rules.get "replace") =
      .bool (read "forced" || read "local") := by
  change follow read (replace.encode id Json.bool) = _
  simp [replace,ArbNodeFlags.wire_any]

theorem wire_reserve (read : String → Bool) :
    follow read (rules.get "reserve") = .bool (!read "seen") := by
  change follow read (reserve.encode id Json.bool) = _
  cases h : read "seen" <;> simp [reserve,Tree.encode,follow,h]

theorem first_contender (seen : Std.HashSet String) (entry : Entry) (rest : List Entry) :
    follow (fun _ => seen.contains entry.destination) (rules.get "reserve") = .bool true ↔
      entry.destination ∈ (choose seen (entry :: rest)).map Entry.destination := by
  rw [wire_reserve]
  cases h : seen.contains entry.destination
  · simp [choose,h]
  · simp [excludes_reserved seen (entry :: rest) _ h]

theorem after_claim (seen : Std.HashSet String) (entry : Entry) (rest : List Entry)
    (fresh : follow (fun _ => seen.contains entry.destination) (rules.get "reserve") = .bool true) :
    choose seen (entry :: rest) = entry :: choose (seen.insert entry.destination) rest ∧
    entry.destination ∉ (choose (seen.insert entry.destination) rest).map Entry.destination := by
  simp [wire_reserve] at fresh
  exact ⟨by simp [choose,fresh],excludes_reserved _ _ _ (by simp)⟩

theorem wire_action (read : String → Bool) :
    follow read (rules.get "action") = .str
      (if !read "present" then "create"
       else if read "link" && read "same" then "skip"
       else if (read "link" && read "own") || read "force" then "replace" else "conflict") := by
  change follow read (action.encode id Json.str) = _
  rw [ArbEdge.follow_correct action id Json.str read (by intro; rfl)]
  change Json.str (action.run read) = _
  cases p : read "present" <;> cases l : read "link" <;> cases s : read "same" <;>
    cases o : read "own" <;> cases f : read "force" <;>
    simp [action,fallback,Tree.run,p,l,s,o,f]

theorem same_no_write (read : String → Bool)
    (p : read "present") (l : read "link") (s : read "same") :
    follow read (rules.get "action") = .str "skip" ∧
    action.trace read = ["present","link","same"] := by
  simp [wire_action,action,Tree.trace,p,l,s]

theorem protect_existing (read : String → Bool)
    (p : read "present") (f : read "force" = false)
    (other : read "link" → read "own" = false ∧ read "same" = false) :
    follow read (rules.get "action") = .str "conflict" := by
  cases l : read "link"
  · simp [wire_action,p,f,l]
  · simp [wire_action,p,f,l,(other l).1,(other l).2]

theorem unknown (s : String) : plan (.str s) = .error invalid := rfl

end Vnpm.Api.ArbBinLinks
