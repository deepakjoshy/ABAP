*&---------------------------------------------------------------------*
*& Report YDJ_DATA_CLUSTER_DEMO
*&---------------------------------------------------------------------*
*& Data clusters in ABAP - EXPORT / IMPORT / DELETE FROM and
*& IMPORT DIRECTORY, across the DATA BUFFER, INTERNAL TABLE, MEMORY and
*& DATABASE media.
*&
*&   The probe numbers below are the probe numbers printed by the report.
*&
*&   1. Two names, two rules  -> the parameter name inside a cluster is
*&                               folded to UPPERCASE by the static form,
*&                               so num1 and NUM1 are one name. A name
*&                               written in mixed case by the DYNAMIC
*&                               form can then never be read by the
*&                               static form. The cluster ID, by
*&                               contrast, is case-sensitive.
*&   2. The stale target      -> IMPORT of a parameter that is not in
*&                               the cluster sets sy-subrc = 0 and
*&                               leaves the target holding its PREVIOUS
*&                               value. Not cleared, not flagged.
*&   3. Replace, not merge    -> a second EXPORT to the same container
*&                               does not add a parameter, it replaces
*&                               the whole cluster. The parameter from
*&                               the first EXPORT is gone, and probe 2's
*&                               silence is how you find out.
*&   4. Medium-bound format   -> the rows of an INTERNAL TABLE cluster
*&                               glued into an xstring and imported with
*&                               FROM DATA BUFFER. OFF BY DEFAULT: the
*&                               doc promises only "a runtime error" for
*&                               a foreign container, and a runtime
*&                               error is not always catchable.
*&   5. Compression           -> the same table to DATA BUFFER with
*&                               COMPRESSION OFF and ON, byte counts
*&                               printed. DATA BUFFER defaults to OFF;
*&                               DATABASE defaults to ON.
*&   6. Structural mismatch   -> a structure imported into a structure
*&                               whose SUBSTRUCTURE has one component
*&                               too many: CX_SY_IMPORT_MISMATCH_ERROR,
*&                               text printed.
*&   7. The rescue, and its   -> the same import with ACCEPTING PADDING
*&      documented defect        succeeds. Then the parenthesis in the
*&                               same doc page: widening INT2 to i
*&                               "(but negative numbers are handled
*&                               incorrectly)". -5 goes in; this probe
*&                               prints what comes out.
*&   8. ABAP memory lifecycle -> round trip, then removal, then the
*&                               sy-subrc = 4 that proves it is gone.
*&   9. The database medium   -> OFF BY DEFAULT (checkbox P_DB). ID case
*&                               sensitivity, the real width of the ID
*&                               key field via DESCRIBE FIELD, the
*&                               FROM wa free fields, IMPORT DIRECTORY,
*&                               and the section-5 experiment that this
*&                               repository's note deliberately does not
*&                               assert. Cleans up after itself.
*&
*& COMPILE-TIME DEPENDENCY: probe 9 references the SAP demo table
*& DEMO_INDX_BLOB (package SABAPDEMOS). That reference is resolved when
*& the program is compiled, not when the checkbox is ticked - so if your
*& system has no ABAP demo content, comment out the TYPES/DATA lines
*& marked PROBE 9 and the FORM probe_9 body. Probes 1 to 8 need no DDIC
*& object and touch no database at all.
*&
*& Sources: ABAP keyword documentation 8.16, ABAPEXPORT_DATA_CLUSTER,
*& ABAPEXPORT_DATA_CLUSTER_MEDIUM, ABAPEXPORT_DATA_CLUSTER_PARAM,
*& ABAPIMPORT_DATA_CLUSTER, ABAPIMPORT_MEDIUM, ABAPIMPORT_PARAMETERLIST,
*& ABAPIMPORT_CONVERSION, ABAPIMPORT_DIRECTORY, ABAPDELETE_CLUSTER,
*& ABENEXPORT_DATA_CLUSTER_INDX, ABENINDX_TYPE_TABLE_AND_SQL.
*&---------------------------------------------------------------------*
REPORT ydj_data_cluster_demo.

*----------------------------------------------------------------------*
* Types
*----------------------------------------------------------------------*
TYPES:
  BEGIN OF ty_item,
    posnr TYPE n LENGTH 6,
    matnr TYPE c LENGTH 18,
    qty   TYPE p LENGTH 8 DECIMALS 3,
  END OF ty_item,
  ty_items TYPE STANDARD TABLE OF ty_item WITH EMPTY KEY.

" Probe 1: the dynamic parameter list. Both columns must be
" character-like; the FIRST column is the name IN THE CLUSTER and is
" taken exactly as written, the SECOND is the name of a data object in
" the program and is not case-sensitive.
TYPES:
  BEGIN OF ty_pline,
    name TYPE string,
    dobj TYPE string,
  END OF ty_pline,
  ty_ptab TYPE STANDARD TABLE OF ty_pline WITH EMPTY KEY.

" Probes 6 and 7: source and target, mirroring the structures in SAP's
" own ACCEPTING PADDING example - the target substructure has one
" component more than the source substructure, which is exactly what the
" default rules forbid and the addition permits.
TYPES:
  BEGIN OF ty_sub_src,
    col2 TYPE decfloat16,
  END OF ty_sub_src,
  BEGIN OF ty_src,
    col1 TYPE string,
    sub  TYPE ty_sub_src,
    col3 TYPE i,
  END OF ty_src,
  BEGIN OF ty_sub_tgt,
    col2 TYPE decfloat16,
    col3 TYPE xstring,
  END OF ty_sub_tgt,
  BEGIN OF ty_tgt,
    col1 TYPE string,
    sub  TYPE ty_sub_tgt,
    col4 TYPE i,
  END OF ty_tgt.

" Probe 4: the row type required by EXPORT TO INTERNAL TABLE - first
" column s or i, second column x. The first column holds the length
" occupied in the second.
TYPES:
  BEGIN OF ty_bline,
    len   TYPE i,
    clstr TYPE x LENGTH 100,
  END OF ty_bline,
  ty_btab TYPE STANDARD TABLE OF ty_bline WITH EMPTY KEY.

*----------------------------------------------------------------------*
* Global data. Probe 1 needs globals because the dynamic parameter list
* names its data objects by NAME, and the runtime has to be able to find
* them.
*----------------------------------------------------------------------*
DATA: gv_num1  TYPE i VALUE 11,
      gv_num2  TYPE i VALUE 22,
      gv_dyn   TYPE i VALUE 0,
      gt_items TYPE ty_items.

CONSTANTS: gc_mem_id TYPE c LENGTH 20 VALUE 'YDJ_DATA_CLUSTER',
           gc_db_id  TYPE c LENGTH 20 VALUE 'YDJ_DC_DEMO',
           gc_db_low TYPE c LENGTH 20 VALUE 'ydj_dc_demo'.

PARAMETERS: p_cat AS CHECKBOX DEFAULT space,   " probe 4 - may short dump
            p_db  AS CHECKBOX DEFAULT space.   " probe 9 - writes to DB

*----------------------------------------------------------------------*
START-OF-SELECTION.
  PERFORM fill_items.
  PERFORM probe_1.
  PERFORM probe_2.
  PERFORM probe_3.
  PERFORM probe_4.
  PERFORM probe_5.
  PERFORM probe_6.
  PERFORM probe_7.
  PERFORM probe_8.
  PERFORM probe_9.

*&---------------------------------------------------------------------*
FORM fill_items.
  DO 2000 TIMES.
    APPEND VALUE ty_item( posnr = sy-index
                          matnr = 'YDJ-COMPRESSIBLE-01'
                          qty   = '1.500' ) TO gt_items.
  ENDDO.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 1 - the parameter name is folded, the cluster ID is not
*&---------------------------------------------------------------------*
FORM probe_1.
  DATA: lv_buf    TYPE xstring,
        lv_target TYPE i.

  WRITE: / '=== Probe 1: name folding in the parameter list ==='.

  " Written by the STATIC form, so the name in the cluster is NUM1.
  EXPORT num1 = gv_num1 TO DATA BUFFER lv_buf.

  lv_target = -1.
  IMPORT NUM1 = lv_target FROM DATA BUFFER lv_buf.
  WRITE: / '  static IMPORT NUM1  : subrc', sy-subrc,
           'value', lv_target.

  lv_target = -1.
  IMPORT num1 = lv_target FROM DATA BUFFER lv_buf.
  WRITE: / '  static IMPORT num1  : subrc', sy-subrc,
           'value', lv_target,
           '<- same name, source code case is irrelevant'.

  " The DYNAMIC form takes the name exactly as written, so this looks
  " for a lower-case NUM1 that does not exist in the cluster.
  gv_dyn = -1.
  DATA(lt_ptab) = VALUE ty_ptab( ( name = `num1` dobj = `gv_dyn` ) ).
  IMPORT (lt_ptab) FROM DATA BUFFER lv_buf.
  WRITE: / '  dynamic, name num1  : subrc', sy-subrc,
           'value', gv_dyn,
           '<- subrc 0, target untouched'.

  gv_dyn = -1.
  lt_ptab = VALUE ty_ptab( ( name = `NUM1` dobj = `gv_dyn` ) ).
  IMPORT (lt_ptab) FROM DATA BUFFER lv_buf.
  WRITE: / '  dynamic, name NUM1  : subrc', sy-subrc,
           'value', gv_dyn.

  " Now the other direction: write a mixed-case name dynamically, which
  " produces a cluster the static form can never read.
  CLEAR lv_buf.
  gv_dyn = 77.
  lt_ptab = VALUE ty_ptab( ( name = `MixedCase` dobj = `gv_dyn` ) ).
  EXPORT (lt_ptab) TO DATA BUFFER lv_buf.

  lv_target = -1.
  IMPORT mixedcase = lv_target FROM DATA BUFFER lv_buf.
  WRITE: / '  mixed-case name, static read: subrc', sy-subrc,
           'value', lv_target,
           '<- unreachable'.

  gv_dyn = -1.
  lt_ptab = VALUE ty_ptab( ( name = `MixedCase` dobj = `gv_dyn` ) ).
  IMPORT (lt_ptab) FROM DATA BUFFER lv_buf.
  WRITE: / '  mixed-case name, dynamic read: subrc', sy-subrc,
           'value', gv_dyn.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 2 - sy-subrc = 0 and a target nobody wrote to
*&---------------------------------------------------------------------*
FORM probe_2.
  DATA: lv_buf   TYPE xstring,
        lv_known TYPE i,
        lv_stale TYPE i.

  WRITE: / '=== Probe 2: the parameter that is not there ==='.

  EXPORT known = gv_num1 TO DATA BUFFER lv_buf.

  lv_known = -1.
  lv_stale = 999.          " pretend this is last iteration's value
  IMPORT known   = lv_known
         missing = lv_stale
         FROM DATA BUFFER lv_buf.

  WRITE: / '  subrc              :', sy-subrc,
         / '  known parameter    :', lv_known,
         / '  missing parameter  :', lv_stale,
           '<- still 999, and subrc says success'.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 3 - the second EXPORT replaces the cluster
*&---------------------------------------------------------------------*
FORM probe_3.
  DATA: lv_buf TYPE xstring,
        lv_a   TYPE i,
        lv_b   TYPE i.

  WRITE: / '=== Probe 3: EXPORT replaces, it does not merge ==='.

  EXPORT para_a = gv_num1
         para_b = gv_num2
         TO DATA BUFFER lv_buf.

  lv_a = -1. lv_b = -1.
  IMPORT para_a = lv_a
         para_b = lv_b
         FROM DATA BUFFER lv_buf.
  WRITE: / '  after first EXPORT : subrc', sy-subrc,
           'a =', lv_a, 'b =', lv_b.

  " "Just update A" - the usual intention, and the usual outcome.
  EXPORT para_a = gv_num2 TO DATA BUFFER lv_buf.

  lv_a = -1. lv_b = -1.
  IMPORT para_a = lv_a
         para_b = lv_b
         FROM DATA BUFFER lv_buf.
  WRITE: / '  after second EXPORT: subrc', sy-subrc,
           'a =', lv_a, 'b =', lv_b,
         / '  b was not updated and not deleted - it was never looked',
           'at. The -1 is probe 2 happening again.'.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 4 - a cluster cannot be moved between media by hand
*&---------------------------------------------------------------------*
FORM probe_4.
  DATA: lt_block TYPE ty_btab,
        lv_cat   TYPE xstring,
        lt_other TYPE ty_items.

  WRITE: / '=== Probe 4: the cluster belongs to its medium ==='.

  IF p_cat IS INITIAL.
    WRITE: / '  skipped - tick P_CAT to run it. The documentation',
           / '  promises only "a runtime error" for an xstring that is',
           / '  not a DATA BUFFER cluster, and not every runtime error',
           / '  is catchable, so this one is opt-in.'.
    RETURN.
  ENDIF.

  EXPORT items = gt_items TO INTERNAL TABLE lt_block.
  WRITE: / '  INTERNAL TABLE cluster rows:', lines( lt_block ).

  " Glue the used part of every row together, in order, exactly as the
  " "just concatenate CLUSTD" idea would.
  LOOP AT lt_block INTO DATA(ls_block).
    CONCATENATE lv_cat ls_block-clstr(ls_block-len)
               INTO lv_cat IN BYTE MODE.
  ENDLOOP.
  WRITE: / '  concatenated bytes         :', xstrlen( lv_cat ).

  TRY.
      IMPORT items = lt_other FROM DATA BUFFER lv_cat.
      WRITE: / '  IMPORT FROM DATA BUFFER    : subrc', sy-subrc,
               'rows', lines( lt_other ).
    CATCH cx_root INTO DATA(lo_err).
      WRITE: / '  IMPORT FROM DATA BUFFER raised:',
               lo_err->get_text( ).
  ENDTRY.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 5 - the compression default depends on the medium
*&---------------------------------------------------------------------*
FORM probe_5.
  DATA: lv_default TYPE xstring,
        lv_off     TYPE xstring,
        lv_on      TYPE xstring.

  WRITE: / '=== Probe 5: COMPRESSION on DATA BUFFER ==='.

  EXPORT items = gt_items TO DATA BUFFER lv_default.
  EXPORT items = gt_items TO DATA BUFFER lv_off COMPRESSION OFF.
  EXPORT items = gt_items TO DATA BUFFER lv_on  COMPRESSION ON.

  WRITE: / '  rows exported      :', lines( gt_items ),
         / '  no addition  bytes :', xstrlen( lv_default ),
         / '  COMPRESSION OFF    :', xstrlen( lv_off ),
         / '  COMPRESSION ON     :', xstrlen( lv_on ),
         / '  If the first two match, the default for this medium is',
           'OFF - which is what the documentation says, and the',
         / '  opposite of the default for TO DATABASE.'.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 6 - the structural type check, and what it is checking against
*&---------------------------------------------------------------------*
FORM probe_6.
  DATA: lv_buf TYPE xstring,
        ls_src TYPE ty_src,
        ls_tgt TYPE ty_tgt.

  WRITE: / '=== Probe 6: structural mismatch on IMPORT ==='.

  ls_src = VALUE ty_src( col1 = `exported today`
                         sub  = VALUE ty_sub_src( col2 = '1.25' )
                         col3 = 42 ).
  EXPORT rec = ls_src TO DATA BUFFER lv_buf.

  " ty_tgt differs from ty_src in two ways: an extra component at the
  " TOP level (allowed by default, filled with its initial value) and an
  " extra component in the SUBSTRUCTURE (not allowed by default).
  TRY.
      IMPORT rec = ls_tgt FROM DATA BUFFER lv_buf.
      WRITE: / '  imported without additions: subrc', sy-subrc.
    CATCH cx_sy_import_mismatch_error INTO DATA(lo_mis).
      WRITE: / '  CX_SY_IMPORT_MISMATCH_ERROR:', lo_mis->get_text( ).
    CATCH cx_root INTO DATA(lo_err).
      WRITE: / '  other exception            :', lo_err->get_text( ).
  ENDTRY.

  WRITE: / '  The check is against the type description STORED IN THE',
           'CLUSTER, not against',
         / '  anything in the program - which is why extending a DDIC',
           'structure can break',
         / '  the import of a cluster written before the extension.'.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 7 - ACCEPTING PADDING, and the defect documented beside it
*&---------------------------------------------------------------------*
FORM probe_7.
  DATA: lv_buf   TYPE xstring,
        ls_src   TYPE ty_src,
        ls_tgt   TYPE ty_tgt,
        lv_buf2  TYPE xstring,
        lv_small TYPE int2,
        lv_wide  TYPE i.

  WRITE: / '=== Probe 7a: the same import with ACCEPTING PADDING ==='.

  ls_src = VALUE ty_src( col1 = `exported today`
                         sub  = VALUE ty_sub_src( col2 = '1.25' )
                         col3 = 42 ).
  EXPORT rec = ls_src TO DATA BUFFER lv_buf.

  TRY.
      IMPORT rec = ls_tgt FROM DATA BUFFER lv_buf ACCEPTING PADDING.
      WRITE: / '  subrc              :', sy-subrc,
             / '  col1               :', ls_tgt-col1,
             / '  sub-col2           :', ls_tgt-sub-col2,
             / '  sub-col3 length    :', xstrlen( ls_tgt-sub-col3 ),
               '<- surplus component, initial value',
             / '  col4               :', ls_tgt-col4,
               '<- surplus top-level component, also initial'.
    CATCH cx_root INTO DATA(lo_err).
      WRITE: / '  unexpected        :', lo_err->get_text( ).
  ENDTRY.

  WRITE: / '=== Probe 7b: the documented wrong answer ==='.

  " The doc says ACCEPTING PADDING lets a source of type s be read into
  " a target of type i, and then adds, in parentheses, that negative
  " numbers are handled incorrectly. Type s cannot be written in ABAP
  " source at all - a data object gets it by referring to a DDIC type
  " INT2, which is what the declaration above does.
  lv_small = -5.
  EXPORT small = lv_small TO DATA BUFFER lv_buf2.

  lv_wide = 0.
  TRY.
      IMPORT small = lv_wide FROM DATA BUFFER lv_buf2 ACCEPTING PADDING.
      WRITE: / '  exported as INT2   :', lv_small,
             / '  imported as i      :', lv_wide,
             / '  subrc              :', sy-subrc.
      IF lv_wide <> lv_small.
        WRITE: / '  The two differ. This is the documented behaviour,',
                 'not a bug in this report.'.
      ELSE.
        WRITE: / '  They match on this kernel. The documentation still',
                 'warns about it, so do',
               / '  not rely on the widening for signed values.'.
      ENDIF.
    CATCH cx_root INTO DATA(lo_err2).
      WRITE: / '  exception          :', lo_err2->get_text( ).
  ENDTRY.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 8 - ABAP memory: round trip, removal, and the proof
*&---------------------------------------------------------------------*
FORM probe_8.
  DATA lv_out TYPE i.

  WRITE: / '=== Probe 8: the ABAP memory medium ==='.

  EXPORT value = gv_num1 TO MEMORY ID gc_mem_id.

  lv_out = -1.
  IMPORT value = lv_out FROM MEMORY ID gc_mem_id.
  WRITE: / '  after EXPORT       : subrc', sy-subrc, 'value', lv_out.

  DELETE FROM MEMORY ID gc_mem_id.
  WRITE: / '  removal            : subrc', sy-subrc,
           '<- 0 found and removed, 4 was not there'.

  lv_out = -1.
  IMPORT value = lv_out FROM MEMORY ID gc_mem_id.
  WRITE: / '  after removal      : subrc', sy-subrc, 'value', lv_out,
         / '  4 is the only return code that tells you the CLUSTER is',
           'absent. Probe 2 is what',
         / '  happens when the cluster is present and the parameter is',
           'not - and that is 0.'.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 9 - the database medium. Writes, reads, lists, and cleans up.
*&---------------------------------------------------------------------*
FORM probe_9.
  DATA: ls_wa   TYPE demo_indx_blob,            " PROBE 9 dependency
        ls_read TYPE demo_indx_blob,            " PROBE 9 dependency
        lt_dir  TYPE STANDARD TABLE OF cdir WITH EMPTY KEY,
        lv_len  TYPE i,
        lv_a    TYPE i,
        lv_b    TYPE i.

  WRITE: / '=== Probe 9: the DATABASE medium ==='.

  IF p_db IS INITIAL.
    WRITE: / '  skipped - tick P_DB to run it. This probe writes two',
           / '  parameters to DEMO_INDX_BLOB area DJ, commits, reads',
           / '  them back, lists the directory, repeats the export with',
           / '  one parameter, then removes the cluster and commits',
           / '  again. Nothing it writes outlives the run.'.
    RETURN.
  ENDIF.

  " The area is written directly in the statement - the documentation
  " requires the two-character area to be specified literally, so it
  " cannot come from the constant the rest of this report uses.
  DESCRIBE FIELD ls_wa-id LENGTH lv_len IN CHARACTER MODE.
  WRITE: / '  ID key field width :', lv_len, 'characters',
         / '  An ID longer than that is truncated ON THE RIGHT, which',
           'silently merges two',
         / '  clusters whose names differ only near the end.'.

  ls_wa-timestamp = CONV #( sy-datum && sy-uzeit ).
  ls_wa-userid    = sy-uname.

  EXPORT para_a = gv_num1
         para_b = gv_num2
         TO DATABASE demo_indx_blob(dj)
         FROM ls_wa
         ID gc_db_id.
  COMMIT WORK.
  WRITE: / '  EXPORT and COMMIT  : written'.

  lv_a = -1. lv_b = -1.
  IMPORT para_a = lv_a
         para_b = lv_b
         FROM DATABASE demo_indx_blob(dj)
         TO ls_read
         ID gc_db_id.
  WRITE: / '  read back          : subrc', sy-subrc,
           'a =', lv_a, 'b =', lv_b,
         / '  free field userid  :', ls_read-userid,
           '<- TO wa returned it, no SELECT needed'.

  lv_a = -1.
  IMPORT para_a = lv_a
         FROM DATABASE demo_indx_blob(dj)
         ID gc_db_low.
  WRITE: / '  same ID lower case : subrc', sy-subrc,
           '<- the ID is case-sensitive'.

  IMPORT DIRECTORY INTO lt_dir
         FROM DATABASE demo_indx_blob(dj)
         ID gc_db_id.
  WRITE: / '  IMPORT DIRECTORY   : subrc', sy-subrc,
           'entries', lines( lt_dir ).
  LOOP AT lt_dir INTO DATA(ls_dir).
    WRITE: /   '    name', ls_dir-name,
               'otype', ls_dir-otype,
               'ftype', ls_dir-ftype,
               'tfill', ls_dir-tfill,
               'fleng', ls_dir-fleng.
  ENDLOOP.

  " The experiment the note refuses to assert: re-export ONE of the two
  " parameters to the same ID and see whether the other one survives.
  EXPORT para_a = gv_num2
         TO DATABASE demo_indx_blob(dj)
         FROM ls_wa
         ID gc_db_id.
  COMMIT WORK.

  lv_a = -1. lv_b = -1.
  IMPORT para_a = lv_a
         para_b = lv_b
         FROM DATABASE demo_indx_blob(dj)
         ID gc_db_id.
  WRITE: / '  after re-export    : subrc', sy-subrc,
           'a =', lv_a, 'b =', lv_b.
  IF lv_b = -1.
    WRITE: / '  para_b is untouched, so the re-export REPLACED the',
             'cluster rather than',
           / '  adding to it - the strict reading is the right one on',
             'this system.'.
  ELSE.
    WRITE: / '  para_b survived the re-export on this system. Do not',
             'build on that - the',
           / '  documentation does not promise it for this medium.'.
  ENDIF.

  DELETE FROM DATABASE demo_indx_blob(dj) ID gc_db_id.
  WRITE: / '  removal            : subrc', sy-subrc.
  COMMIT WORK.

  lv_a = -1.
  IMPORT para_a = lv_a
         FROM DATABASE demo_indx_blob(dj)
         ID gc_db_id.
  WRITE: / '  after removal      : subrc', sy-subrc,
           '<- 4, and the table is as it was'.
ENDFORM.
