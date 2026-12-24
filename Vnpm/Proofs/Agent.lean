import Vnpm.Config.Agent

namespace Vnpm.Config.Agent

/-- Replacement language of a regular expression with no capture groups.
The four special sequences consume two characters, other input consumes one. -/
inductive Expansion (text : String) (start : Nat) (token : String) : List Char → String → Prop
  | done : Expansion text start token [] ""
  | dollar {xs result} : Expansion text start token xs result →
      Expansion text start token ('$' :: '$' :: xs) ("$" ++ result)
  | matched {xs result} : Expansion text start token xs result →
      Expansion text start token ('$' :: '&' :: xs) (token ++ result)
  | left {xs result} : Expansion text start token xs result →
      Expansion text start token ('$' :: '`' :: xs) ((text.take start).copy ++ result)
  | right {xs result} : Expansion text start token xs result →
      Expansion text start token ('$' :: '\'' :: xs) ((text.drop (start + token.length)).copy ++ result)
  | ordinary {c xs result} : (c = '$' → ∀ d ∈ xs.head?, d ∉ ['$', '&', '`', '\'']) →
      Expansion text start token xs result →
      Expansion text start token (c :: xs) (String.singleton c ++ result)

theorem expand_sound (text : String) (start : Nat) (token out : String) (xs : List Char) :
    ∃ rendered, Expansion text start token xs rendered ∧
      expand text start token out xs = out ++ rendered := by
  induction out, xs using expand.induct text start token with
  | case1 out => exact ⟨"",.done,by simp [expand]⟩
  | case2 out rest ih =>
    obtain ⟨s,hs,eq⟩ := ih
    refine ⟨_,.dollar hs,?_⟩
    rw [expand,eq,String.push_eq_append,String.append_assoc]
    rfl
  | case3 out rest ih =>
    obtain ⟨s,hs,eq⟩ := ih
    exact ⟨_,.matched hs,by rw [expand,eq,String.append_assoc]⟩
  | case4 out rest ih =>
    obtain ⟨s,hs,eq⟩ := ih
    exact ⟨_,.left hs,by rw [expand,eq,String.append_assoc]⟩
  | case5 out rest ih =>
    obtain ⟨s,hs,eq⟩ := ih
    exact ⟨_,.right hs,by rw [expand,eq,String.append_assoc]⟩
  | case6 out c rest dollar matched left right ih =>
    obtain ⟨s,hs,eq⟩ := ih
    have plain : c = '$' → ∀ d ∈ rest.head?, d ∉ ['$', '&', '`', '\''] := by
      rintro rfl
      cases rest <;> simp_all
    refine ⟨_,.ordinary plain hs,?_⟩
    rw [expand,eq,String.push_eq_append,String.append_assoc] <;> assumption

theorem Expansion.complete {text token value : String} {start : Nat} {xs : List Char}
    (spec : Expansion text start token xs value) (out : String) :
    expand text start token out xs = out ++ value := by
  induction spec generalizing out with
  | done => simp [expand]
  | dollar _ ih => rw [expand,ih,String.push_eq_append,String.append_assoc]; rfl
  | matched _ ih | left _ ih | right _ ih => rw [expand,ih,String.append_assoc]
  | ordinary plain _ ih =>
    rw [expand,ih,String.push_eq_append,String.append_assoc] <;>
      rintro _ rfl rfl <;> simp at plain

theorem Expansion.unique {text token a b : String} {start : Nat} {xs : List Char}
    (first : Expansion text start token xs a) (second : Expansion text start token xs b) : a = b := by
  have eq := (first.complete "").symm.trans (second.complete "")
  simpa using eq

theorem literal_expansion (text : String) (start : Nat) (token : String) (xs : List Char)
    (literal : '$' ∉ xs) : Expansion text start token xs (String.ofList xs) := by
  induction xs with
  | nil => exact .done
  | cons x xs ih =>
    simp only [List.mem_cons,not_or] at literal
    rw [String.ofList_cons]
    exact .ordinary (fun eq => (literal.1 eq.symm).elim) (ih literal.2)

theorem step_width (text name value : String) (st : Nat × String) (part : String) :
    (step text name value st part).1 = st.1 + 1 + part.length := by
  dsimp only [step]
  split <;> rfl

theorem consumed (text name value : String) (st : Nat × String) (parts : List String) :
    (parts.foldl (step text name value) st).1 =
      st.1 + (String.join (parts.map ("{" ++ ·))).length := by
  induction parts generalizing st with
  | nil => simp
  | cons a as ih =>
    rw [List.foldl_cons,ih,step_width,List.map_cons,String.join_cons]
    simp only [String.length_append,show "{".length = 1 by rfl]
    omega

theorem step_hit (text name value : String) (st : Nat × String) (part : String)
    (matched : (part.take (name ++ "}").length).copy.toLower = name ++ "}") :
    ∃ result, Expansion text st.1 ("{" ++ (part.take (name ++ "}").length).copy)
      value.toList result ∧ (step text name value st part).2 =
        st.2 ++ result ++ (part.drop (name ++ "}").length).copy := by
  obtain ⟨s,hs,eq⟩ := expand_sound text st.1 ("{" ++ (part.take (name ++ "}").length).copy)
    st.2 value.toList
  exact ⟨s,hs,by simp only [step,matched,beq_self_eq_true,ite_true,eq]⟩

theorem step_literal (text name value : String) (st : Nat × String) (part : String)
    (plain : value.contains '$' = false) :
    (step text name value st part).2 = st.2 ++ piece name value part := by
  have absent : '$' ∉ value.toList := by simpa using plain
  have eq : expand text st.1 ("{" ++ (part.take (name ++ "}").length).copy) st.2 value.toList =
      st.2 ++ value := by
    simpa only [String.ofList_toList] using
      (literal_expansion text st.1 ("{" ++ (part.take (name ++ "}").length).copy)
        value.toList absent).complete st.2
  have copy (s : String.Slice) : s.toString = s.copy := rfl
  simp only [step,piece,eq,String.append_assoc,copy]
  split <;> rfl

theorem replace_fold (text name value : String) :
    replace text name value =
      let pieces := text.splitOn "{"
      let first := pieces.headD ""
      (pieces.tail.foldl (step text name value) (first.length,first)).2 := by
  unfold replace
  split
  · rfl
  · rename_i literal
    have plain : value.contains '$' = false := by simpa only [Bool.not_eq_true] using literal
    have loop (parts : List String) (st : Nat × String) :
        (parts.foldl (step text name value) st).2 =
          st.2 ++ String.join (parts.map (piece name value)) := by
      induction parts generalizing st with
      | nil => simp
      | cons x xs ih =>
        rw [List.foldl_cons,ih,step_literal _ _ _ _ _ plain,List.map_cons,String.join_cons,
          String.append_assoc]
    dsimp only
    rw [loop]

end Vnpm.Config.Agent
