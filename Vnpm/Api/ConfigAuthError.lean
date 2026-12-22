import Vnpm.Api.ConfigAuth

namespace Vnpm.Api.ConfigAuthError

open Config.Auth

def line : Json → Option String
  | .null => some ""
  | .arr [.str key,.str layer] => some (explain layer key none)
  | .arr [.str key,.str dest,.str layer] => some (explain layer key (some dest))
  | _ => none

def plan : Json → Result
  | .arr entries => do
    let some rows := entries.mapM line | throw invalid
    return .str (diagnostic rows)
  | _ => .error invalid

end Vnpm.Api.ConfigAuthError
