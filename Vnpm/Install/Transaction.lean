namespace Vnpm.Install.Transaction

/-- An item can represent a whole packed subtree. The separate empty
    directory constructor is used for parents created during a commit. -/
inductive Slot (α : Type) where
  | empty
  | directory
  | item (value : α)
  deriving Repr, BEq

abbrev Store (α : Type) := String → Slot α

inductive Action where
  | mkdir (path : String)
  | rmdir (path : String)
  | move (source destination : String)
  deriving Repr, BEq

def Action.inverse : Action → Action
  | .mkdir path => .rmdir path
  | .rmdir path => .mkdir path
  | .move src dst => .move dst src

def Action.paths : Action → List String
  | .mkdir p | .rmdir p => [p]
  | .move src dst => [src,dst]

def put (s : Store α) (k : String) (v : Slot α) : Store α :=
  fun x => if x = k then v else s x

/-- Check the exact endpoints of a filesystem operation. In particular
    rename must never overwrite an occupied destination. -/
def step (s : Store α) (a : Action) : Option (Store α) :=
  match a with
  | .mkdir p => match s p with
    | .empty => some (put s p .directory)
    | _ => none
  | .rmdir p => match s p with
    | .directory => some (put s p .empty)
    | _ => none
  | .move src dst =>
    match s src, s dst with
    | .empty, _ => none
    | v, .empty => some (put (put s src .empty) dst v)
    | _, _ => none

def run (s : Store α) : List Action → Option (Store α)
  | [] => some s
  | a :: rest => (step s a).bind fun t => run t rest

def undo (done : List Action) := done.reverse.map Action.inverse

end Vnpm.Install.Transaction
