// Data AST for cluster-fmt: flat arena-indexed JDoc (works across LLVM, CL-IL, and Windows)
// Node kinds:
//   0 = null
//   1 = bool   (ival: 0 or 1)
//   2 = number (sval: exact lexeme for lossless precision)
//   3 = string (sval: decoded UTF-8 string)
//   4 = array  (vals: vector[int] of child node ids)
//   5 = object (keys: vector[string], vals: vector[int])

struct JNode:
    kind: int
    ival: int
    sval: string
    keys: vector[string]
    vals: vector[int]

struct JDoc:
    nodes: vector[JNode]
    root: int
    ok: int
    err: string
    err_line: int
    err_col: int

fn jdoc_new() -> JDoc:
    return JDoc(nodes: vector[JNode](), root: -1, ok: 1, err: "", err_line: 0, err_col: 0)

fn jdoc_err(msg: string, line: int, col: int) -> JDoc:
    return JDoc(nodes: vector[JNode](), root: -1, ok: 0, err: msg, err_line: line, err_col: col)

fn jdoc_add_null(&d: JDoc) -> int:
    id := d.nodes.len()
    d.nodes.push(JNode(kind: 0, ival: 0, sval: "null", keys: vector[string](), vals: vector[int]()))
    return id

fn jdoc_add_bool(&d: JDoc, v: int) -> int:
    id := d.nodes.len()
    sv := if v != 0: "true" else: "false"
    d.nodes.push(JNode(kind: 1, ival: if v != 0: 1 else: 0, sval: sv, keys: vector[string](), vals: vector[int]()))
    return id

fn jdoc_add_num(&d: JDoc, lex: string) -> int:
    id := d.nodes.len()
    d.nodes.push(JNode(kind: 2, ival: 0, sval: lex, keys: vector[string](), vals: vector[int]()))
    return id

fn jdoc_add_str(&d: JDoc, s: string) -> int:
    id := d.nodes.len()
    d.nodes.push(JNode(kind: 3, ival: 0, sval: s, keys: vector[string](), vals: vector[int]()))
    return id

fn jdoc_add_arr(&d: JDoc) -> int:
    id := d.nodes.len()
    d.nodes.push(JNode(kind: 4, ival: 0, sval: "", keys: vector[string](), vals: vector[int]()))
    return id

fn jdoc_add_obj(&d: JDoc) -> int:
    id := d.nodes.len()
    d.nodes.push(JNode(kind: 5, ival: 0, sval: "", keys: vector[string](), vals: vector[int]()))
    return id

fn jdoc_arr_push(&d: JDoc, arr_id: int, child_id: int):
    d.nodes[arr_id].vals.push(child_id)

fn jdoc_obj_set(&d: JDoc, obj_id: int, key: string, val_id: int):
    // Replace existing key if present, else append
    n := d.nodes[obj_id].keys.len()
    mut i := 0
    while i < n:
        if d.nodes[obj_id].keys[i] == key:
            d.nodes[obj_id].vals[i] = val_id
            return
        i += 1
    d.nodes[obj_id].keys.push(key)
    d.nodes[obj_id].vals.push(val_id)

fn jdoc_type_name(kind: int) -> string:
    if kind == 0: return "null"
    if kind == 1: return "boolean"
    if kind == 2: return "number"
    if kind == 3: return "string"
    if kind == 4: return "array"
    if kind == 5: return "object"
    return "unknown"
