import Vnpm.CLI.Catalog

namespace Vnpm.CLI

structure Spelling where
  key : String
  target : String

def spellings : List Spelling :=
  catalog.flatMap fun c => (c.name :: c.aliases).map fun key => ⟨key, c.name⟩

/-- npm converts each ASCII capital individually, including the initial character. -/
def normalize (raw : String) : String :=
  String.ofList <| raw.toList.flatMap fun c =>
    if c.isUpper then ['-', c.toLower] else [c]

/-- Ambiguity is determined by distinct spellings, even for aliases of the same command. -/
def select? (key : String) (entries : List Spelling) : Option Spelling :=
  match entries.find? (fun e => e.key == key) with
  | some e => some e
  | none =>
    match entries.filter (fun e => e.key.startsWith key) with
    | [e] => some e
    | _ => none

def resolve? (raw : String) : Option String :=
  (select? (normalize raw) spellings).map Spelling.target

end Vnpm.CLI
