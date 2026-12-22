import Vnpm.Api.Pack

namespace Vnpm.Api.PackInput

open Package Registry.SourcePolicy

/-- Only the original request, explicit package name, and base directory
    enter resolution. A JS object's computed type, registry flag, fetch
    address, integrity and resolved URL are not authority. -/
structure Input where
  cwd : String
  home : String
  base : String
  name : Option String
  raw : String

def valid (i : Input) : Bool :=
  Pack.absolute i.cwd && Pack.absolute i.home && !i.base.contains '\x00' &&
    !i.name.any (·.contains '\x00') && !i.raw.contains '\x00'

def context (i : Input) : Spec.Context :=
  ⟨Config.Path.absolute i.cwd i.base, i.home⟩

def parse (i : Input) : Except Error Spec.Result := do
  if !valid i then throw invalid
  let result := match i.name with
    | none => Spec.parse (context i) i.raw
    | some name => Spec.resolve (context i) name i.raw
  result.mapError (fun e => {code := e.code,message := e.message})

def sameGit (repo : Spec.Git) (spec : Spec.Result) : Bool :=
  match spec.source with
  | .git actual => decide (actual = repo)
  | _ => false

/-- A Git fetcher consumes a string again. Verify that building this
    string from a structured input has not selected a different source. -/
def replay (ctx : Spec.Context) (s : Spec.Result) : Bool :=
  match s.source with
  | .git g => (Spec.parse ctx s.request.raw).toOption.any (sameGit g)
  | _ => true

def describe (s : Spec.Result) (ignore write : Bool) : Json :=
  .arr [.str (kind s),.str s.request.raw,Pack.describe s ignore write]

def decideSource (ctx : Spec.Context) (s : Spec.Result) (policy : Json)
    (ignore write : Bool) : Result := do
  Pack.authorize s policy true false
  if !replay ctx s then throw invalid
  return describe s ignore write

def prepare (i : Input) (policy : Json) (ignore write : Bool) : Result := do
  decideSource (context i) (← parse i) policy ignore write

def plan : Json → Result
  | .arr [.str cwd,.str home,.str base,.null,.str raw,.obj policy,.bool ignore,.bool write] =>
    prepare ⟨cwd,home,base,none,raw⟩ (.obj policy) ignore write
  | .arr [.str cwd,.str home,.str base,.str name,.str raw,.obj policy,.bool ignore,.bool write] =>
    prepare ⟨cwd,home,base,some name,raw⟩ (.obj policy) ignore write
  | _ => .error invalid

end Vnpm.Api.PackInput
