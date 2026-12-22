import Vnpm.Api.ExecLookup
import Vnpm.Proofs.ExecCommand
import Vnpm.Proofs.ApiHook

namespace Vnpm.Api.ExecLookup

open Config Exec

theorem alias_first (key : String) (value : String × Bool) (rest : List Bin) (name : Option String)
    (same : ∀ entry ∈ rest, entry.2 = value) :
    select ((key,value) :: rest) name = some key := by
  have all : rest.all (·.2 == value) = true := List.all_eq_true.mpr fun e h => beq_iff_eq.mpr (same e h)
  simp [select,selectBin,all]

theorem named_only {key : String} {value : String × Bool} {rest : List Bin} {name : Option String}
    {chosen : String} (many : ∃ entry ∈ rest, entry.2 ≠ value)
    (ok : select ((key,value) :: rest) name = some chosen) :
    ∃ raw id, name = some raw ∧ chosen = commandName raw ∧
      (chosen,id,true) ∈ ((key,value) :: rest : List Bin) := by
  have diff : rest.all (·.2 == value) = false := by
    obtain ⟨x,inList,ne⟩ := many
    apply Bool.eq_false_iff.mpr
    intro all
    exact ne (beq_iff_eq.mp (List.all_eq_true.mp all x inList))
  cases name with
  | none => simp [select,selectBin,diff] at ok
  | some raw =>
    simp only [select,selectBin,diff,bind,Option.bind,Bool.false_eq_true,ite_false] at ok
    split at ok
    · rename_i found
      cases ok
      obtain ⟨⟨n,id,b⟩,member,matchKey⟩ := List.any_eq_true.mp found
      simp only [Bool.and_eq_true,beq_iff_eq] at matchKey
      obtain ⟨rfl,rfl⟩ := matchKey
      exact ⟨raw,id,rfl,rfl,member⟩
    · contradiction

theorem selected_own {rows : List Bin} {wanted : Option String} {chosen : String}
    (ok : select rows wanted = some chosen) : ∃ target, (chosen,target) ∈ rows := by
  cases rows with
  | nil => simp [select,selectBin] at ok
  | cons entry rest =>
    obtain ⟨key,value⟩ := entry
    by_cases many : ∃ entry ∈ rest, entry.2 ≠ value
    · obtain ⟨_,id,_,_,member⟩ := named_only many ok
      exact ⟨(id,true),member⟩
    · have same : ∀ entry ∈ rest, entry.2 = value := by
        intro item h
        exact Decidable.byContradiction fun ne => many ⟨item,h,ne⟩
      rw [alias_first _ _ _ _ same] at ok
      cases ok
      exact ⟨value,List.mem_cons_self⟩

theorem missing {rows : List Bin} {wanted : Option String} {key : String}
    (absent : ∀ value, (key,value) ∉ rows) : select rows wanted ≠ some key := by
  intro h
  obtain ⟨v,member⟩ := selected_own h
  exact absent v member

theorem ancestor_count (start : String) :
    (Path.ancestors start).length = (Path.components start).length + 1 := by
  suffices ∀ (parts dirs : List String),
      (parts.foldl (fun paths name => Path.absolute (paths.headD "/") name :: paths) dirs).length =
        parts.length + dirs.length from this (Path.components start) ["/"]
  intro parts
  induction parts with
  | nil => simp
  | cons part rest ih =>
    intro dirs
    simp only [List.foldl_cons,ih,List.length_cons]
    omega

theorem nearest_first (start name folded : String) (root : Option String) :
    probes start name folded root <+: localBins start name := List.take_prefix ..

theorem origin {start name folded : String} {root : Option String} {probe : BinProbe}
    (h : probe ∈ probes start name folded root) :
    ∃ path ∈ Path.ancestors start, probe.directory = Path.absolute path "node_modules/.bin" ∧
      probe.file = Path.absolute probe.directory name := by
  have member := List.mem_of_mem_take h
  obtain ⟨path,source,rfl⟩ := List.mem_map.mp member
  exact ⟨path,source,rfl,rfl⟩

theorem include_boundary (start name folded root : String) (before after : List String)
    (chain : Path.ancestors folded = before ++ root :: after)
    (first : root ∉ before) :
    probes start name folded (some root) = (localBins start name).take (before.length + 1) := by
  have pass : ∀ a ∈ before, (a != root) = true := by
    intro a mem
    exact bne_iff_ne.mpr (fun h => first (h ▸ mem))
  simp [probes,count,chain,List.takeWhile_append_of_pos pass]

theorem no_boundary (start name folded root : String)
    (length : (Path.components start).length = (Path.components folded).length)
    (missingRoot : root ∉ Path.ancestors folded) :
    probes start name folded (some root) = localBins start name := by
  have pass : ∀ a ∈ Path.ancestors folded, (a != root) = true := by
    intro a mem
    exact bne_iff_ne.mpr (fun h => missingRoot (h ▸ mem))
  have all : (Path.ancestors folded).takeWhile (· != root) = Path.ancestors folded := by
    simpa using (List.takeWhile_append_of_pos (l₂ := []) pass)
  apply List.take_of_length_le
  simp [localBins,count,all,ancestor_count,length]

end Vnpm.Api.ExecLookup
