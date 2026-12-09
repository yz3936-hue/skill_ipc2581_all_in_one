; Rebuild a uniquely identified film on the temporary copy only.
procedure(ovRepair(film name mapping)
  let((args domains maps replacement)
    domains = film->domains
    maps = film->ipc2581
    unless(member("ipc2581" domains) domains = cons("ipc2581" domains))
    unless(member(mapping maps) maps = cons(mapping maps))
    args = list(name ?layers film->groupMembers ?domains domains ?ipc2581 maps
      ?negative film->negative ?rotation film->rotation ?sequence film->sequence
      ?xOffset car(film->offset) ?yOffset cadr(film->offset)
      ?mirrored film->mirrored ?fullContact film->fullContact
      ?undefineLineWidth film->undefineLineWidth ?shapeBoundingBox film->shapeBoundingBox
      ?suppressUnconnectPads film->suppressUnconnectPads
      ?drawMissingPadApertures film->drawMissingPadApertures
      ?useApertureRotation film->useApertureRotation ?suppressShapeFill film->suppressShapeFill
      ?vectorBasedPad film->vectorBasedPad ?drawHolesOnly film->drawHolesOnly)
    axlDeleteObject(film)
    apply('axlFilmCreate args)
    replacement = axlGetParam(strcat("artwork:" name))
    replacement && member(mapping replacement->ipc2581) && member("ipc2581" replacement->domains)
  )
)
; v39: log the two independent settings before any repair; no new mutation API.
procedure(ovRecordFilm(port detail phase layer name film desired)
  fprintf(port "%s\t%s\t%s\t%s\t%s\n" layer name
    if(member("ipc2581" film->domains) then "YES" else "NO")
    if(member(desired film->ipc2581) then "YES" else "NO") desired)
  fprintf(detail "%s layer=%L film=%L domains=%L ipc2581=%L members=%L negative=%L rotation=%L offset=%L mirrored=%L\n"
    phase layer name film->domains film->ipc2581 film->groupMembers
    film->negative film->rotation film->offset film->mirrored)
)
; v49: record every Film (name, domains, IPC category, members) for the
; SolderMask / PasteMask / Silkscreen check. Read-only; errors never stop ovFilms.
procedure(ovJoin(items sep)
  let((out)
    out = ""
    foreach(item items
      out = strcat(out if(out == "" then "" else sep)
        if(stringp(item) then item else sprintf(nil "%L" item))))
    out
  )
)
procedure(ovDumpFilms()
  let((port group)
    port = outfile(strcat(ovJob "/films_all.tsv"))
    when(port
      fprintf(port "# film\tdomains\tipc2581\tmembers\n")
      foreach(name axlGetParam("artwork")->groupMembers
        group = axlGetParam(strcat("artwork:" name))
        when(group
          fprintf(port "%s\t%s\t%s\t%s\n" name ovJoin(group->domains ",")
            ovJoin(group->ipc2581 ",") ovJoin(group->groupMembers "|"))))
      close(port))
  )
)
; Runs only in the SI and Final working copies.
procedure(ovFilms()
  let((copper films report before after detail matches group etches desired valid changed)
    copper = axlGetParam("paramLayerGroup:ETCH")->groupMembers
    films = axlGetParam("artwork")->groupMembers
    report = outfile(strcat(ovJob "/layers.tsv"))
    before = outfile(strcat(ovJob "/film_before.tsv"))
    after = outfile(strcat(ovJob "/film_after.tsv"))
    detail = outfile(strcat(ovJob "/film_settings.log"))
    unless(before && after && detail ovStop("Cannot record Film settings"))
    errset(ovDumpFilms() t)
    fprintf(before "# layer\tfilm\tipc_domain\texpected_mapping\tcategory\n")
    fprintf(after "# layer\tfilm\tipc_domain\texpected_mapping\tcategory\n")
    valid = length(copper) >= 2
    foreach(layer copper
      matches = nil
      foreach(name films
        group = axlGetParam(strcat("artwork:" name))
        etches = setof(entry group->groupMembers
          rexMatchp("^ETCH/" upperCase(entry)))
        when(length(etches) == 1 && upperCase(car(etches)) == strcat("ETCH/" upperCase(layer))
          ; An explicitly non-copper film is not an etch-film candidate.
          when(null(group->ipc2581) || member("outer" group->ipc2581) || member("inner" group->ipc2581)
            matches = cons(name matches)
          )
        )
      )
      if(length(matches) == 1 then
        group = axlGetParam(strcat("artwork:" car(matches)))
        desired = if(member(upperCase(layer) '("TOP" "BOTTOM")) then "outer" else "inner")
        ovRecordFilm(before detail "BEFORE" layer car(matches) group desired)
        if(group->ipc2581 && !member(desired group->ipc2581) then
          fprintf(report "ERROR\t%s\tConflicting mapping: %s\n" layer car(matches))
          valid = nil
        else
          changed = !member("ipc2581" group->domains) || !member(desired group->ipc2581)
          when(changed
            if(ovRepair(group car(matches) desired) then
              fprintf(report "REPAIR\t%s\t%s\n" layer car(matches))
            else
              fprintf(report "ERROR\t%s\tCannot rebuild Film: %s\n" layer car(matches))
              valid = nil
            )
          )
          group = axlGetParam(strcat("artwork:" car(matches)))
          ovRecordFilm(after detail "AFTER" layer car(matches) group desired)
          fprintf(report "LAYER\t%s\t%s\n" layer car(matches))
        )
      else
        fprintf(report "ERROR\t%s\tCandidates: %L\n" layer matches)
        valid = nil
      )
    )
    when(valid
      ovSaveSource()
      fprintf(report "READY\n")
    )
    close(report)
    close(before)
    close(after)
    close(detail)
  )
)
 ; v38: controller verifies extracta/IPC before allowing SI open to be skipped.
procedure(ovPrepareSource()
  if(isFile(strcat(ovJob "/source_direct.ready")) then
    unless(isFile(strcat(ovJob "/source.xml")) && isFile(strcat(ovJob "/layers.tsv"))
      ovStop("Direct SI export files missing"))
    ovApiLog(strcat("SI_OPEN_SKIPPED " ovJob))
    ovMark("source_skipped")
  else
    ovMark("source_open_started")
    unless(errset(ovOpen("source.brd") t) ovStop("Cannot identify source.brd"))
    ovFilms()
  )
)
procedure(ovManufacturing(fileName)
  let((port)
    port = outfile(strcat(ovJob "/" fileName))
    foreach(layer axlGetParam("paramLayerGroup:MANUFACTURING")->groupMembers
      fprintf(port "%s\n" layer)
    )
    close(port)
  )
)

; Every signal lives in a fresh, numbered job directory.
procedure(ovWait(name)
  let((path)
    path = strcat(ovJob "/" name)
    while(!isFile(path) ipcSleep(1))
  )
)
procedure(ovMark(name)
  let((port)
    port = outfile(strcat(ovJob "/" name))
    close(port)
  )
)
procedure(ovCurrentName()
  let((current)
    current = axlCurrentDesign()
    if(stringp(current) then upperCase(car(last(parseString(current "/\\")))) else "")
  )
)
procedure(ovIsBoard(name)
  member(ovCurrentName() list(upperCase(name) upperCase(car(parseString(name ".")))))
)
procedure(ovStop(reason)
  let((port)
    port = outfile(strcat(ovJob "/problem.tmp"))
    fprintf(port "%s | current=%L\n" reason axlCurrentDesign())
    close(port)
    ovMark("problem.ready")
    ; Controller terminates only this private Editor on failure.
    ovWait("halted.no.resume")
  )
)
; v33: no-confirm is scoped to one explicitly allowed private-copy open.
procedure(ovApiLog(message)
  let((port)
    port = outfile(strcat(ovRoot "/api_operations.log") "a")
    when(port fprintf(port "%s\n" message) close(port))
  )
)
procedure(ovOpenPrivate(path)
  let((allowed previous result)
    allowed = list(strcat(ovRoot "/anchor.brd")
      strcat(ovJob "/source.brd") strcat(ovJob "/target.brd")
      strcat(ovJob "/imported.brd") strcat(ovJob "/overlay_saved.brd"))
    unless(member(path allowed) ovStop("API open outside private allowlist"))
    unless(isFile(path) ovStop("API open file missing"))
    previous = axlGetVariable("NOCONFIRM")
    ovApiLog(strcat("OPEN_BEGIN " path))
    unwindProtect(
      progn(
        axlSetVariable("NOCONFIRM" t)
        result = errset(axlOpenDesign(?design path ?mode "wf" ?noMru t) t)
      )
      progn(
        if(previous then axlSetVariable("NOCONFIRM" previous)
          else axlUnsetVariable("NOCONFIRM"))
        ovApiLog(strcat("OPEN_CONFIRM_STATE_RESTORED " path))
      )
    )
    unless(result ovStop("API open raised SKILL error; see journal"))
    ovApiLog(strcat("OPEN_RETURN " path))
    result
  )
)

procedure(ovOpen(name)
  let((path)
    path = strcat(ovJob "/" name)
    unless(isFile(path) ovStop(strcat("File missing: " name)))
    ovOpenPrivate(path)
    changeWorkingDir(ovJob)
    unless(ovIsBoard(name) ovStop(strcat("Open failed: " name)))
    ovMark(strcat(car(parseString(name ".")) ".open"))
  )
)
procedure(ovSaveOverlay()
  let((path)
    unless(ovIsBoard("imported.brd") ovStop("Save: expected imported.brd"))
    path = strcat(ovJob "/overlay_saved.brd")
    when(isFile(path) ovStop("Save destination already exists"))
    ovApiLog(strcat("SAVE_BEGIN " path))
    errset(axlSaveDesign(?design path ?noMru t ?noConfirm t) t)
    ovApiLog(strcat("SAVE_RETURN " path))
    unless(isFile(path) ovStop("Save failed: overlay_saved.brd missing"))
  )
)
procedure(ovAnchor()
  ovOpenPrivate(strcat(ovRoot "/anchor.brd"))
  unless(ovIsBoard("anchor.brd") ovStop("Cannot release working board"))
)

; Save the repaired SI to a fresh filename, never over source.brd.
procedure(ovSaveSource()
  let((path result)
    unless(ovIsBoard("source.brd") ovStop("Save SI: expected source.brd"))
    path = strcat(ovJob "/source_prepared.brd")
    when(isFile(path) ovStop("Save SI destination already exists"))
    ovApiLog(strcat("SAVE_BEGIN " path))
    result = errset(axlSaveDesign(?design path ?noMru t ?noConfirm t) t)
    ovApiLog(strcat("SAVE_RETURN " path))
    unless(result ovStop("Save SI failed: SKILL error"))
    unless(isFile(path) ovStop("Save SI failed: source_prepared.brd missing"))
  )
)

; v49.1: old IPC reference layers in the Final working copy.
; Only MANUFACTURING/IPC_* or IPC-* subclasses are touched, and only after the
; controller writes ipc_clear.go (the user chose to overwrite). A layer must be
; empty (by database lookup) before its subclass is removed. Saved to a new file.
procedure(ovIpcNames()
  setof(name axlGetParam("paramLayerGroup:MANUFACTURING")->groupMembers
    rexMatchp("^IPC[_-]" upperCase(name)))
)
; v49.2: board-level objects from the database. Each attribute is read inside
; errset, so an attribute missing in one release is skipped.
procedure(ovLayerObjects(path)
  let((design out key)
    design = axlDBGetDesign()
    out = nil
    key = upperCase(path)
    foreach(attr '(shapes rectangles lines text)
      foreach(obj car(errset(get(design attr) nil))
        when(stringp(obj->layer) && upperCase(obj->layer) == key
          out = cons(obj out))))
    out
  )
)
; v49.4: graphics on one layer through the find filter. NEVER enable
; "invisible": in v49.3 it made select-all board-wide and deleted Final graphics.
; Symbols, pins, vias and nets are never enabled. Callers additionally keep only
; objects whose own layer is the target layer (ovOnLayer).
procedure(ovObjLayer(obj)
  let((layer)
    layer = car(errset(obj->layer nil))
    unless(stringp(layer) layer = car(errset(obj->parent->layer nil)))
    if(stringp(layer) then upperCase(layer) else nil)
  )
)
procedure(ovOnLayer(objs path)
  let((key)
    key = upperCase(path)
    setof(obj objs ovObjLayer(obj) == key)
  )
)
procedure(ovSelectGraphics(path buttons)
  let((ok found)
    axlClearSelSet()
    ok = car(errset(axlSetFindFilter(?enabled cons("noall" buttons)
      ?onButtons cons("noall" buttons)) t))
    found = nil
    when(ok
      axlVisibleDesign(nil)
      axlVisibleLayer(path t)
      axlUIWUpdate(nil)
      errset(axlAddSelectAll() t)
      found = axlGetSelSet()
      axlClearSelSet())
    found
  )
)
; Object types still on a layer, for the log when Allegro refuses to remove it.
procedure(ovLayerDiag(path)
  let((objs counts text)
    objs = append(ovLayerObjects(path) ovSelectGraphics(path '("alltypes")))
    counts = nil
    foreach(obj objs
      text = sprintf(nil "%L" obj->objType)
      if(assoc(text counts)
        then rplaca(cdr(assoc(text counts)) plus(1 cadr(assoc(text counts))))
        else counts = cons(list(text 1) counts)))
    counts
  )
)
procedure(ovSaveCleanTarget()
  let((path result)
    unless(ovIsBoard("target.brd") ovStop("Clean save: expected target.brd"))
    path = strcat(ovJob "/target_clean.brd")
    when(isFile(path) ovStop("Clean save destination already exists"))
    ovApiLog(strcat("SAVE_BEGIN " path))
    result = errset(axlSaveDesign(?design path ?noMru t ?noConfirm t) t)
    ovApiLog(strcat("SAVE_RETURN " path))
    unless(result ovStop("Save cleaned Final failed: SKILL error"))
    unless(isFile(path) ovStop("Save cleaned Final failed: target_clean.brd missing"))
  )
)
procedure(ovClearOldIpc()
  let((names port diag vis objs selected path dbCount selCount rejected)
    names = ovIpcNames()
    when(names
      unless(ovIsBoard("target.brd") ovStop("Clear IPC: expected target.brd"))
      port = outfile(strcat(ovJob "/ipc_existing.txt"))
      foreach(name names fprintf(port "%s\n" name))
      close(port)
      ovMark("ipc_found")
      ovWait("ipc_decision")
      unless(isFile(strcat(ovJob "/ipc_clear.go"))
        ovStop("Final already has IPC layers; overwrite declined"))
      vis = axlVisibleGet()
      port = outfile(strcat(ovJob "/ipc_cleared.txt"))
      fprintf(port "# layer\tdatabase_objects\tselected_graphics\tignored_other_layers\n")
      foreach(name names
        path = strcat("MANUFACTURING/" name)
        objs = ovLayerObjects(path)
        dbCount = length(objs)
        foreach(obj objs errset(axlDeleteObject(obj) nil))
        selected = ovSelectGraphics(path '("lines" "shapes" "linesegs" "shapesegs" "voidsegs" "figures" "text"))
        ; Only objects whose own layer is this IPC layer are ever deleted.
        objs = ovOnLayer(selected path)
        selCount = length(objs)
        rejected = length(selected) - selCount
        when(objs errset(axlDeleteObject(objs) nil))
        errset(axlDBRefreshId(nil) nil)
        ; Allegro refuses to delete a subclass that still holds data.
        errset(axlDeleteObject(axlLayerGet(path)) t)
        when(member(name ovIpcNames())
          fprintf(port "%s\t%d\t%d\t%d\tNOT_REMOVED\n" path dbCount selCount rejected)
          close(port)
          axlVisibleSet(vis)
          diag = outfile(strcat(ovJob "/ipc_clear_diag.txt"))
          fprintf(diag "layer\t%s\nremaining_object_types\t%L\n" path ovLayerDiag(path))
          close(diag)
          ovStop(strcat("Cannot remove old IPC layer (objects remain, see ipc_clear_diag.txt): " path)))
        fprintf(port "%s\t%d\t%d\t%d\n" path dbCount selCount rejected)
      )
      close(port)
      axlVisibleSet(vis)
      axlUIWUpdate(nil)
      when(ovIpcNames() ovStop("Old IPC layers remain after clearing"))
      ovManufacturing("before.txt")
      ovSaveCleanTarget()
      ovMark("target_cleaned")
    )
  )
)
; Snapshot explicit palette indices; restore Final values after IPC import.
procedure(ovCaptureColors()
  let((group layer path rgb)
    unless(ovIsBoard("target.brd") || ovIsBoard("target_clean.brd")
      ovStop("Color snapshot: expected target.brd"))
    ovFinalCopper = axlGetParam("paramLayerGroup:ETCH")->groupMembers
    ovOriginalColors = nil
    ovImportedColors = nil
    ovOriginalPalette = nil
    ovYellowIndex = nil
    ; Include background 0. Read by index to avoid assumptions about 'all ordering.
    for(index 0 192
      rgb = axlColorGet(index)
      unless(listp(rgb) && length(rgb) == 3
        ovStop(sprintf(nil "Cannot read Final palette index %d" index)))
      ovOriginalPalette = cons(list(index list(car(rgb) cadr(rgb) caddr(rgb))) ovOriginalPalette)
      when(index > 0 && equal(rgb '(255 255 0)) && null(ovYellowIndex)
        ovYellowIndex = index)
    )
    unless(ovYellowIndex ovStop("Final palette has no RGB 255/255/0 yellow; no palette changes made"))
    foreach(className axlGetParam("paramLayerGroup")->groupMembers
      group = axlGetParam(strcat("paramLayerGroup:" className))
      foreach(subName group->groupMembers
        path = strcat(className "/" subName)
        layer = axlLayerGet(path)
        when(layer
          ovOriginalColors = cons(list(path layer->color) ovOriginalColors)
        )
      )
    )
    unless(ovOriginalColors ovStop("Cannot capture Final layer colors"))
  )
)
procedure(ovCheckPalette()
  foreach(entry ovOriginalPalette
    unless(equal(cadr(entry) axlColorGet(car(entry)))
      ovStop(sprintf(nil "Final palette verification failed at index %d" car(entry)))))
)
procedure(ovRestorePalette()
  let((port current result)
    port = outfile(strcat(ovJob "/palette_restore.txt"))
    foreach(entry ovOriginalPalette
      current = axlColorGet(car(entry))
      unless(equal(current cadr(entry))
        fprintf(port "RESTORE\t%d\t%L\t%L\n" car(entry) current cadr(entry))
        result = errset(axlColorSet(car(entry) cadr(entry)) t)
        unless(result
          close(port)
          ovStop(sprintf(nil "Cannot restore Final palette index %d" car(entry))))
        unless(equal(axlColorGet(car(entry)) cadr(entry))
          close(port)
          ovStop(sprintf(nil "Final palette restore failed at index %d" car(entry))))
      )
    )
    fprintf(port "FINAL_PALETTE_RESTORED\n")
    close(port)
    ovCheckPalette()
  )
)
procedure(ovApplyYellow()
  let((layer path port)
    unless(ovIsBoard("imported.brd") ovStop("Color update: expected imported.brd"))
    unless(equal(ovFinalCopper axlGetParam("paramLayerGroup:ETCH")->groupMembers)
      ovStop("Final copper layer names/order changed during batch import"))
    ovRestorePalette()
    ; Restore any original layer assignment changed by the importer.
    foreach(entry ovOriginalColors
      layer = axlLayerGet(car(entry))
      unless(layer ovStop(strcat("Original layer missing: " car(entry))))
      unless(layer->color == cadr(entry)
        layer->color = cadr(entry)
        axlLayerSet(layer)
      )
    )
    foreach(name axlGetParam("paramLayerGroup:MANUFACTURING")->groupMembers
      when(rexMatchp("^IPC[_-]" upperCase(name))
        path = strcat("MANUFACTURING/" name)
        unless(assoc(path ovOriginalColors)
          layer = axlLayerGet(path)
          unless(layer ovStop(strcat("Cannot access imported layer: " path)))
          layer->color = ovYellowIndex
          axlLayerSet(layer)
          ovImportedColors = cons(path ovImportedColors)
        )
      )
    )
    unless(ovImportedColors ovStop("No new IPC layers to color"))
    axlVisibleUpdate(t)
    port = outfile(strcat(ovJob "/colors_applied.txt"))
    fprintf(port "YELLOW_RGB\t255\t255\t0\n")
    foreach(path ovImportedColors fprintf(port "YELLOW\t%s\n" path))
    close(port)
  )
)
procedure(ovVerifyColors()
  let((layer port)
    unless(ovIsBoard("overlay_saved.brd") ovStop("Color verify: expected overlay_saved.brd"))
    ovCheckPalette()
    unless(equal(ovFinalCopper axlGetParam("paramLayerGroup:ETCH")->groupMembers)
      ovStop("Final copper layer names/order changed after save"))
    foreach(entry ovOriginalColors
      layer = axlLayerGet(car(entry))
      unless(layer ovStop(strcat("Original layer missing after save: " car(entry))))
      unless(layer->color == cadr(entry)
        ovStop(strcat("Final layer color changed: " car(entry))))
    )
    foreach(path ovImportedColors
      layer = axlLayerGet(path)
      unless(layer ovStop(strcat("IPC layer missing after save: " path)))
      unless(equal(axlColorGet(layer->color) '(255 255 0))
        ovStop(strcat("IPC layer is not yellow after save: " path)))
    )
    unless(ovImportedColors ovStop("No IPC color verification targets"))
    port = outfile(strcat(ovJob "/colors_verified.txt"))
    fprintf(port "FINAL_COLORS_UNCHANGED\nIPC_YELLOW_VERIFIED\n")
    close(port)
  )
)
