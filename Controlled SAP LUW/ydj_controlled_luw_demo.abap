*&---------------------------------------------------------------------*
*& Report YDJ_CONTROLLED_LUW_DEMO
*&---------------------------------------------------------------------*
*& The controlled SAP LUW - transactional phases (CL_ABAP_TX) and the
*& API classifications (IF_ABAP_TX_*) that carry transactional
*& contracts.
*&
*& WHY THIS DEMO IS SHAPED THE WAY IT IS
*&
*&   WRITE is forbidden in BOTH transactional phases. The restriction
*&   table lists it next to the dynpro statements:
*&     "Dynpro processing ... MESSAGE without INTO, WRITE, STOP"  - / -
*&   And the save phase cannot be left again:
*&     "The scope of the save transactional phase extends to the end of
*&      the internal session. Other than ending the internal session,
*&      there is no way to reset the transactional phase."
*&
*&   So a report that sets a phase can never print again. Probes 1-4
*&   below therefore do ALL of their output BEFORE any phase is set,
*&   and probe 5 - the only one that sets one - is the LAST executable
*&   statement of the program, with nothing after it. That shape is the
*&   lesson, not a workaround.
*&
*&   The probe numbers below are the probe numbers printed by the
*&   report.
*&
*&   1. Is it here?        -> CL_ABAP_TX is a class of newer releases.
*&                            This probe asks the system rather than
*&                            assuming, so the report also runs on an
*&                            older stack.
*&   2. The six contracts  -> SAVE, MODIFY, FUNCTIONAL, SURFACE, READ
*&                            and COMPLETE exist as IF_ABAP_TX_*
*&                            interfaces. Probed one by one, so you
*&                            read YOUR release's list instead of
*&                            trusting this file's.
*&   3. A contract is an   -> the component type in a tx_contract
*&      enumerated type       structure is IF_ABAP_TX_<x>=>TY. This
*&                            probe resolves that type and prints the
*&                            KIND the system reports, so you can
*&                            compare it against 'k' (enum) yourself.
*&   4. The reflection API -> CL_ABAP_BEHVDESCR=>GET_CONTRACTS reads
*&                            the classifications off a class whose
*&                            CCDEF include you cannot see. PRESENCE
*&                            PROBE ONLY - this demo does not call it,
*&                            because the row type of its CONTRACTS
*&                            parameter is not documented in the pages
*&                            cited below and is not invented here.
*&   5. The latch          -> OFF BY DEFAULT. Calls CL_ABAP_TX=>MODIFY
*&                            dynamically, as the last statement of
*&                            the program. Nothing prints afterwards,
*&                            because nothing CAN.
*&
*& Nothing in this report writes to the database, takes a lock, or
*& issues a COMMIT WORK. Probes 1-4 are pure RTTI reads.
*&
*& describe_by_name raises the CLASSIC exception TYPE_NOT_FOUND, not a
*& class-based one, so TRY/CATCH cx_root would NOT catch it. The
*& CALL METHOD ... EXCEPTIONS form below is the only one that works -
*& see ../Runtime Type Services#readme.
*&
*& Docs:
*&   https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPRAP_CL_ABAP_TX.html
*&   https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPAPI_CLASSIFICATION.html
*&   https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/ABAPINVALID_STMTS_IN_TX.html
*&---------------------------------------------------------------------*
REPORT ydj_controlled_luw_demo.

PARAMETERS p_latch AS CHECKBOX DEFAULT abap_false.

*&---------------------------------------------------------------------*
*& Helper: resolve a type or class name and report what came back.
*& Returns abap_true if the name resolved.
*&---------------------------------------------------------------------*
CLASS lcl_probe DEFINITION.

  PUBLIC SECTION.

    CLASS-METHODS resolve
      IMPORTING iv_name         TYPE string
      RETURNING VALUE(rv_found) TYPE abap_bool.

ENDCLASS.

CLASS lcl_probe IMPLEMENTATION.

  METHOD resolve.

    DATA lo_type TYPE REF TO cl_abap_typedescr.

    " Fixed length, so the label is blank-padded to a column instead
    " of being cut with a substring access - lv_pad(42) on a STRING
    " shorter than 42 raises CX_SY_RANGE_OUT_OF_BOUNDS.
    DATA lv_pad TYPE c LENGTH 24.

    lv_pad = iv_name.

    " Classic exception. There is no class-based variant of this call.
    CALL METHOD cl_abap_typedescr=>describe_by_name
      EXPORTING  p_name         = iv_name
      RECEIVING  p_descr_ref    = lo_type
      EXCEPTIONS type_not_found = 4.

    IF sy-subrc <> 0.
      rv_found = abap_false.
      WRITE: / '  ', lv_pad, 'not available on this system'.
      RETURN.
    ENDIF.

    rv_found = abap_true.
    WRITE: / '  ', lv_pad, 'kind', lo_type->kind,
             'type_kind', lo_type->type_kind.

  ENDMETHOD.

ENDCLASS.

*&---------------------------------------------------------------------*
START-OF-SELECTION.

  DATA lv_name     TYPE string.
  DATA lv_found    TYPE abap_bool.
  DATA lv_count    TYPE i.
  DATA lt_contract TYPE STANDARD TABLE OF string WITH EMPTY KEY.

  WRITE: / 'CONTROLLED SAP LUW - what this system actually has'.
  WRITE: / '=================================================='.

*----------------------------------------------------------------------*
* 1. Is CL_ABAP_TX available at all?
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '1. CL_ABAP_TX - the class that sets a transactional phase'.

  lv_found = lcl_probe=>resolve( `CL_ABAP_TX` ).

  IF lv_found = abap_false.
    WRITE: / '   This release has no controlled SAP LUW. Probes 2-5'.
    WRITE: / '   report the same, and nothing below can dump.'.
  ENDIF.

*----------------------------------------------------------------------*
* 2. The six transactional contracts, probed individually.
*    Doc: "The following transactional contracts are available ...
*          SAVE, MODIFY, FUNCTIONAL, SURFACE, READ, COMPLETE"
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '2. The IF_ABAP_TX_* classification interfaces'.

  lt_contract = VALUE #( ( `SAVE` )
                         ( `MODIFY` )
                         ( `FUNCTIONAL` )
                         ( `SURFACE` )
                         ( `READ` )
                         ( `COMPLETE` ) ).

  LOOP AT lt_contract INTO DATA(lv_contract).

    lv_name = |IF_ABAP_TX_{ lv_contract }|.

    lv_found = lcl_probe=>resolve( lv_name ).

    IF lv_found = abap_true.
      lv_count = lv_count + 1.
    ENDIF.

  ENDLOOP.

  WRITE: / '   contracts present:', lv_count, 'of 6'.

*----------------------------------------------------------------------*
* 3. The component type of a tx_contract structure is an ENUMERATED
*    type: the components are "typed with an enumerated type (ty)
*    available in the IF_ABAP_TX_* interfaces".
*
*    If the name form below does not resolve on your release, the
*    probe says so rather than guessing - the classic exception is
*    handled, so this cannot dump either way.
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '3. The TY component - a contract is an enum constant'.

  lv_found = lcl_probe=>resolve( `IF_ABAP_TX_SAVE=>TY` ).

  IF lv_found = abap_true.
    WRITE: / '   type_kind k means an enumerated type, so the whole'.
    WRITE: / '   enum ruleset applies. See ../Enumerated Types#readme.'.
  ENDIF.

*----------------------------------------------------------------------*
* 4. Reading classifications off somebody else's class.
*    Presence probe only - see the header comment.
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '4. CL_ABAP_BEHVDESCR - the classification reflection API'.

  lv_found = lcl_probe=>resolve( `CL_ABAP_BEHVDESCR` ).

  IF lv_found = abap_true.
    WRITE: / '   GET_CONTRACTS( name, kind ) returns the contracts.'.
    WRITE: / '   kind = K selects a class. Run it in ADT, or press F2'.
    WRITE: / '   on a method to read its contract.'.
  ENDIF.

*----------------------------------------------------------------------*
* 5. THE LATCH. Everything above has already printed.
*
*    This is deliberately the last executable block of the program.
*    Once CL_ABAP_TX=>MODIFY has run, a WRITE in this program is a
*    contract violation - and in an ABAP Cloud context, or with the
*    checkpoint group CC_STMT active, a runtime error rather than a
*    warning. In a plain classic system with CC_STMT off the doc is
*    explicit that "the controlled SAP LUW has no effect", so you will
*    see nothing happen at all. That silence is the point of README
*    section 12, and it is why this probe cannot report its own
*    success: any line it printed to say "the phase is set" would
*    itself be the violation.
*
*    Called dynamically so that this report still COMPILES on a
*    release without CL_ABAP_TX. CX_SY_DYN_CALL_ERROR covers the
*    illegal-class and illegal-method cases - see
*    ../Dynamic Method Calls#readme.
*----------------------------------------------------------------------*
  IF p_latch = abap_false.
    SKIP.
    WRITE: / '5. The phase latch is OFF. Tick the checkbox to set the'.
    WRITE: / '   modify phase as the last act of this program.'.
    SKIP.
    WRITE: / 'Done. No database access, no locks, no COMMIT WORK.'.
  ELSE.
    SKIP.
    WRITE: / '5. Setting the modify transactional phase NOW.'.
    WRITE: / '   This is the final output of this program by design:'.
    WRITE: / '   WRITE is illegal in both phases, and the phase cannot'.
    WRITE: / '   be reset before the internal session ends.'.

    TRY.
        CALL METHOD ('CL_ABAP_TX')=>('MODIFY').
      CATCH cx_sy_dyn_call_error.
        " Only reachable on a release without the class. Printing here
        " is safe precisely BECAUSE the phase was never set.
        WRITE: / '   CL_ABAP_TX=>MODIFY not callable - phase unchanged.'.
    ENDTRY.

  ENDIF.
