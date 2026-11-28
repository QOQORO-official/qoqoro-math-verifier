## The mechanics solver without the page: the scene model, the solver and the examples.
## Used by the app (mechanics.nim) and by the native tests.
import std/[json, jsonutils, math, strutils, tables, sequtils]
import ../sym/linsolve
export linsolve
include model, mech, examples
