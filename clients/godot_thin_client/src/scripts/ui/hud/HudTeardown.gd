extends RefCounted
class_name HudTeardown
## Releases the HUD's RefCounted controllers and models when the HUD is freed (#1142).
##
## The controllers hold each other in loops — a typed member pointing at a sibling, a stored
## Callable, a lambda (a lambda keeps its RefCounted `self` alive) — and a loop never reaches a
## reference count of zero, so without this every one of them is reported as leaked at exit.
## Rather than every controller keeping a hand-written `release()` that goes stale the first time
## someone adds a field, this walks the graph from the HUD's own members once and empties every
## reference each object holds: Object members to null, Callables to empty, Arrays/Dictionaries
## swapped for empty ones, and every signal connection the object emits dropped. With no edges left, nothing
## holds anything, and the objects free as their last outside reference goes.
##
## Only RefCounted objects carrying one of the game's own scripts are touched. Nodes are freed by
## the tree, and Resources (textures, themes, scripts) are shared engine data, not HUD state.

const OWN_SCRIPT_ROOT := "res://src/"


## Walks every RefCounted reachable from `root`'s script members and releases each one.
## Call it from the root's NOTIFICATION_PREDELETE, when nothing can call into the HUD again.
static func release_from(root: Object) -> void:
    var found: Array[RefCounted] = []
    var seen: Dictionary = {}
    var queue: Array = []
    _enqueue_members(root, queue)
    while not queue.is_empty():
        var obj: Object = queue.pop_back()
        var id := obj.get_instance_id()
        if seen.has(id):
            continue
        seen[id] = true
        found.append(obj)
        _enqueue_members(obj, queue)
    for obj in found:
        _release(obj)


## Pushes onto `queue` every HUD-owned RefCounted that `owner`'s script members reach,
## looking inside Arrays, Dictionaries and the target of a Callable.
static func _enqueue_members(owner: Object, queue: Array) -> void:
    for prop in owner.get_property_list():
        if not (prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
            continue
        _collect(owner.get(prop.name), queue)


static func _collect(value: Variant, queue: Array) -> void:
    match typeof(value):
        TYPE_OBJECT:
            if _is_own(value):
                queue.append(value)
        TYPE_CALLABLE:
            var target: Object = (value as Callable).get_object()
            if _is_own(target):
                queue.append(target)
        TYPE_ARRAY:
            for item in value:
                _collect(item, queue)
        TYPE_DICTIONARY:
            for key in value:
                _collect(key, queue)
                _collect(value[key], queue)


static func _is_own(value: Variant) -> bool:
    if not is_instance_valid(value):
        return false
    if not (value is RefCounted) or value is Resource:
        return false
    var script: Script = value.get_script()
    return script != null and script.resource_path.begins_with(OWN_SCRIPT_ROOT)


## Empties every reference `obj` holds: its outgoing signal connections and each script member.
static func _release(obj: Object) -> void:
    for sig in obj.get_signal_list():
        for conn in obj.get_signal_connection_list(sig.name):
            obj.disconnect(sig.name, conn.callable)
    for prop in obj.get_property_list():
        if not (prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
            continue
        var value: Variant = obj.get(prop.name)
        match typeof(value):
            TYPE_OBJECT:
                obj.set(prop.name, null)
            TYPE_CALLABLE:
                obj.set(prop.name, Callable())
            # A container is REPLACED by an empty one of the same type, never cleared in place: the
            # member may share it with something that outlives the HUD (an autoload, a fixture), and
            # emptying it would reach out of the HUD to break that holder.
            TYPE_ARRAY:
                var empty_array: Array = (value as Array).duplicate()
                empty_array.clear()
                obj.set(prop.name, empty_array)
            TYPE_DICTIONARY:
                var empty_dict: Dictionary = (value as Dictionary).duplicate()
                empty_dict.clear()
                obj.set(prop.name, empty_dict)
