import Vnpm.Config.Schema

namespace Vnpm.CLI.Npx

open Config

inductive Mode where
  | flags
  | value
  | possible
  | discard
  | arguments
  deriving Repr, DecidableEq, Inhabited

structure State where
  mode : Mode := .flags
  words : List String := []
  removed : List String := []
  deriving Repr, BEq

def removedSwitches := ["always-spawn", "ignore-existing", "shell-auto-fallback"]
def removedOptions := ["npm", "node-arg", "n"]

def switch (key : String) :=
  ["no-install", "quiet", "q", "version", "v", "help", "h"].contains key ||
    (kinds.lookup key).any (·.boolean)

def required (key : String) :=
  ["package", "p", "cache", "userconfig", "call", "c", "shell"].contains key

def name (arg : String) := (arg.dropWhile (· == '-')).toString

def render (parts : List String) := String.intercalate "=" parts

def push (s : State) (word : String) (mode : Mode := .flags) :=
  {s with words := word :: s.words, mode}

def flag (s : State) (raw key : String) (rhs : List String) : State :=
  let word := match key with
    | "p" => render ("--package" :: rhs)
    | "shell" => render ("--script-shell" :: rhs)
    | "no-install" => "--yes=false"
    | _ => raw
  let mode := if !rhs.isEmpty || switch key then Mode.flags
    else if required key then Mode.value else Mode.possible
  push s word mode

def positional (s : State) (raw : String) :=
  if raw == "--" then push s raw .arguments
  else push (push s "--") raw .arguments

def forward (s : State) (raw : String) : Option State :=
  if s.mode == .arguments then some (push s raw .arguments)
  else if s.mode == .discard then some {s with mode := .flags}
  else if s.mode == .value || (s.mode == .possible && !raw.startsWith "-") then some (push s raw)
  else if raw == "--" || !raw.startsWith "-" then some (positional s raw)
  else none

/-- Retain the original word through value consumption. Only a shorthand
    can detach an =value into another argument. Recursion then consumes
    at least one field, even when that value is another shorthand. -/
def consume (s : State) (raw : String) : List String → State
  | [] => s
  | part :: rhs =>
      let key := name part
      if removedSwitches.contains key || removedOptions.contains key then
        let mode := if removedOptions.contains key && rhs.isEmpty then Mode.discard else Mode.flags
        {s with removed := key :: s.removed, mode}
      else if ["p","shell","no-install"].contains key then flag s raw key rhs
      else match shorthands.lookup key with
        | some (first :: more) =>
          let next := more.foldl (fun r value => push r value) (flag s first (name first) [])
          if rhs.isEmpty then next
          else
            let value := render rhs
            match forward next value with
            | some out => out
            | none => consume next value rhs
        | _ => flag s raw key rhs

def step (s : State) (arg : String) :=
  match forward s arg with
  | some out => out
  | none => consume s arg (arg.splitOn "=")

def rewrite (args : List String) : State := args.foldl step {}

def State.args (s : State) := "exec" :: s.words.reverse

def State.warning (s : State) : String :=
  if s.removed.isEmpty then "" else
    String.join (s.removed.reverse.map fun key => s!"npx: the --{key} argument has been removed.\n") ++
      "See `npm help exec` for more information\n"

end Vnpm.CLI.Npx
