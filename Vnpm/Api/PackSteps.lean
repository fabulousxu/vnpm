import Vnpm.Api.Pack

namespace Vnpm.Api.PackSteps

inductive Step where
  | prepack | refresh | prepare | archive | cache | write | postpack
  deriving Repr, DecidableEq

def label : Step → String
  | .prepack => "prepack"
  | .refresh => "refresh"
  | .prepare => "prepare"
  | .archive => "archive"
  | .cache => "cache"
  | .write => "write"
  | .postpack => "postpack"

/-- Check bundled overrides on the original manifest before this schedule.
    Prepare uses a fresh manifest, postpack uses the original document.
    A failure stops execution before the next action. -/
def schedule (directory hooks cache write : Bool) : List Step :=
  (if directory then
    if hooks then [.prepack, .refresh, .prepare] else [.refresh]
   else []) ++ [.archive] ++
  (if cache then [.cache] else []) ++ (if write then [.write] else []) ++
  (if directory && hooks then [.postpack] else [])

def plan : Json → Result
  | .arr [.bool dir,.bool hooks,.bool cache,.bool write] =>
    .ok (.arr ((schedule dir hooks cache write).map fun step => .str (label step)))
  | _ => .error invalid

def during (step : Step) : Bool := [Step.refresh,.prepare,.archive].contains step

def groups (dir hooks memo disk : Bool) : List (List Step) :=
  let all := schedule dir hooks memo disk
  [all.takeWhile (!during ·),all.filter during,(all.dropWhile (!during ·)).dropWhile during]

def phases : Json → Result
  | .arr [.bool dir,.bool hooks,.bool memo,.bool disk] =>
    .ok (.arr ((groups dir hooks memo disk).map fun items =>
      .arr (items.map fun item => .str (label item))))
  | _ => .error invalid

def retriable (code : String) :=
  ["ENOENT","EISDIR","EINTEGRITY","Z_DATA_ERROR"].contains code

def retry : Json → Result
  | .arr [.str code,.bool repeated] =>
    .ok (.arr [.bool (retriable code),.bool (retriable code && !repeated)])
  | _ => .error invalid

end Vnpm.Api.PackSteps
