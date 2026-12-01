*&---------------------------------------------------------------------*
*& Report YDJ_MESH_DEMO
*&---------------------------------------------------------------------*
*& Meshes and mesh paths - TYPES BEGIN OF MESH, ASSOCIATION ... ON,
*& forward / inverse / transitive mesh associations, and the statements
*& that accept a mesh path where a table name would normally go.
*&
*&   The probe numbers below are the probe numbers printed by the
*&   report.
*&
*&   1. To-many, read as one   -> a mesh path expression returns ONE
*&                               line even when the association is
*&                               to-many: "the first line found is
*&                               read". The LOOP over the same path
*&                               prints how many there really were.
*&                               Also: the source structure of an
*&                               initial association does NOT have to
*&                               exist as a line in the root node, and
*&                               line_exists( ) over a mesh path does
*&                               not raise when nothing matches.
*&   2. Path extension         -> a path extension reports each line of
*&      deduplicates              the follow-on node ONCE, "even if it
*&                               was found more than once". Four
*&                               bookings reach two agencies; the LOOP
*&                               prints the agency count, not the
*&                               booking count. There is no DISTINCT
*&                               anywhere in the source text.
*&   3. + versus *             -> the transitive variants of a
*&                               reflexive association. * includes the
*&                               source line and therefore REQUIRES it
*&                               to exist in the node; + does not. So
*&                               with a source key that is a parent
*&                               value but not a row, * returns the
*&                               EMPTY set while + returns the whole
*&                               subtree. The probe then inserts the
*&                               missing row and runs both again.
*&   4. MODIFY, no             -> MODIFY mesh_path FROM wa silently
*&      TRANSPORTING             does not transport the columns of the
*&                               ON condition of the association used,
*&                               nor primary key columns of a sorted or
*&                               hashed last path node. The probe sends
*&                               a work area in which every column
*&                               differs and prints what survived.
*&   5. INSERT multiplies      -> one line_spec line inserted through a
*&                               path extension creates one line PER
*&                               line described by the preceding
*&                               association, with the ON columns
*&                               filled in for you. Counts printed
*&                               before and after - the report asserts
*&                               nothing, it shows what your kernel
*&                               did.
*&   6. The missing word       -> DELETE mesh_path deletes EVERY line
*&                               the result describes. DELETE TABLE
*&                               mesh_path deletes exactly one. The
*&                               word TABLE is the only difference.
*&                               Only the multi-line form runs here;
*&                               see README section 9 for why.
*&
*& NO database access, NO locks, NO COMMIT WORK, NO screens. The mesh
*& is built from literals in fill_mesh, which is called again before
*& each probe that changes it, so the probes do not contaminate each
*& other and every number printed is reproducible.
*&
*& Notes: Meshes (README.md in this folder)
*& Docs : https://help.sap.com/doc/abapdocu_816_index_htm/8.16/en-US/
*&        ABENABAP_MESHES, ABAPTYPES_MESH, ABAPTYPES_MESH_ASSOCIATION,
*&        ABENMESH_PATH, ABENMESH_PATH_ASSOC, ABENMESH_PATH_ASSOC_COND,
*&        ABENMESH_PATH_EXPRESSION, ABENMESH_LOOP, ABENMESH_FOR,
*&        ABENMESH_INSERT, ABENMESH_MODIFY, ABENMESH_DELETE,
*&        ABENMESH_SET_ASSOCIATION
*&---------------------------------------------------------------------*
REPORT ydj_mesh_demo.

TYPES:
  BEGIN OF ty_carrier,
    carrid TYPE c LENGTH 3,
    name   TYPE c LENGTH 18,
  END OF ty_carrier,

  BEGIN OF ty_flight,
    carrid TYPE c LENGTH 3,
    connid TYPE n LENGTH 4,
    cityto TYPE c LENGTH 18,
  END OF ty_flight,

  BEGIN OF ty_booking,
    bookid   TYPE n LENGTH 6,
    carrid   TYPE c LENGTH 3,
    connid   TYPE n LENGTH 4,
    agencyid TYPE c LENGTH 4,
    pax      TYPE i,
  END OF ty_booking,

  BEGIN OF ty_agency,
    agencyid TYPE c LENGTH 4,
    aname    TYPE c LENGTH 18,
  END OF ty_agency,

  BEGIN OF ty_org,
    orgid  TYPE c LENGTH 4,
    parent TYPE c LENGTH 4,
  END OF ty_org,

  tt_carrier TYPE HASHED TABLE OF ty_carrier
               WITH UNIQUE KEY carrid,

  tt_flight  TYPE SORTED TABLE OF ty_flight
               WITH UNIQUE KEY carrid connid,

  tt_booking TYPE SORTED TABLE OF ty_booking
               WITH NON-UNIQUE KEY carrid connid,

  tt_agency  TYPE HASHED TABLE OF ty_agency
               WITH UNIQUE KEY agencyid,

  tt_org     TYPE SORTED TABLE OF ty_org
               WITH UNIQUE KEY orgid
               WITH NON-UNIQUE SORTED KEY parentkey COMPONENTS parent.

* The mesh type. In every ON condition the LEFT operand is a column of
* the TARGET node and the RIGHT operand is a column of the START node.
* So ON carrid = carrid is not a tautology: it reads
* flights-carrid = carriers-carrid.
TYPES:
  BEGIN OF MESH ty_mesh,
    carriers TYPE tt_carrier
               ASSOCIATION _flights TO flights
                 ON carrid = carrid
                 USING KEY primary_key,
    flights  TYPE tt_flight
               ASSOCIATION _bookings TO bookings
                 ON carrid = carrid AND connid = connid
                 USING KEY primary_key,
    bookings TYPE tt_booking
               ASSOCIATION _agency TO agencies
                 ON agencyid = agencyid
                 USING KEY primary_key,
    agencies TYPE tt_agency,
    orgs     TYPE tt_org
               ASSOCIATION _children TO orgs
                 ON parent = orgid
                 USING KEY parentkey,
  END OF MESH ty_mesh.

DATA gs_mesh TYPE ty_mesh.

START-OF-SELECTION.
  PERFORM probe_1.
  PERFORM probe_2.
  PERFORM probe_3.
  PERFORM probe_4.
  PERFORM probe_5.
  PERFORM probe_6.

*&---------------------------------------------------------------------*
*& Rebuilds the whole mesh from literals. Called before every probe
*& that modifies it, so no probe can be explained by a previous one.
*&---------------------------------------------------------------------*
FORM fill_mesh.
  CLEAR gs_mesh.

  gs_mesh-carriers = VALUE tt_carrier(
    ( carrid = 'AA' name = 'American' )
    ( carrid = 'LH' name = 'Lufthansa' )
    ( carrid = 'ZZ' name = 'No Flights Air' ) ).

  gs_mesh-flights = VALUE tt_flight(
    ( carrid = 'AA' connid = '0017' cityto = 'NEW YORK' )
    ( carrid = 'AA' connid = '0064' cityto = 'SAN FRANCISCO' )
    ( carrid = 'AA' connid = '0555' cityto = 'CHICAGO' )
    ( carrid = 'LH' connid = '0400' cityto = 'FRANKFURT' ) ).

* Four bookings on AA. Three of them point at the SAME agency.
  gs_mesh-bookings = VALUE tt_booking(
    ( bookid = '000101' carrid = 'AA' connid = '0017'
      agencyid = 'A001' pax = 2 )
    ( bookid = '000102' carrid = 'AA' connid = '0017'
      agencyid = 'A002' pax = 1 )
    ( bookid = '000103' carrid = 'AA' connid = '0064'
      agencyid = 'A001' pax = 4 )
    ( bookid = '000104' carrid = 'AA' connid = '0555'
      agencyid = 'A001' pax = 3 ) ).

  gs_mesh-agencies = VALUE tt_agency(
    ( agencyid = 'A001' aname = 'Alpha Travel' )
    ( agencyid = 'A002' aname = 'Beta Travel' ) ).

* A hierarchy whose root key R0 is referenced as a parent but is NOT
* itself a row. That absence is the whole point of probe 3.
  gs_mesh-orgs = VALUE tt_org(
    ( orgid = 'N1' parent = 'R0' )
    ( orgid = 'N2' parent = 'R0' )
    ( orgid = 'N3' parent = 'N1' )
    ( orgid = 'N4' parent = 'N3' ) ).
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 1 - a to-many association read through a table expression
*&---------------------------------------------------------------------*
FORM probe_1.
  DATA: lv_count TYPE i,
        ls_from  TYPE ty_carrier.

  PERFORM fill_mesh.
  WRITE: / '=== Probe 1: to-many, read as one line ==='.

  DATA(ls_aa) = gs_mesh-carriers[ carrid = 'AA' ].

* A mesh path expression. The association is to-many and nothing in
* this line says so.
  DATA(ls_one) = gs_mesh-carriers\_flights[ ls_aa ].
  WRITE: / '  expression returned connid :', ls_one-connid,
         /                     '  cityto :', ls_one-cityto.

* The same path, iterated.
  CLEAR lv_count.
  LOOP AT gs_mesh-carriers\_flights[ ls_aa ] INTO DATA(ls_f).
    lv_count = lv_count + 1.
    WRITE: / '  LOOP row                   :', ls_f-connid, ls_f-cityto.
  ENDLOOP.
  WRITE: / '  rows the path described    :', lv_count.

* The source of an initial association is an ordinary structure and is
* NOT looked up in the root node. ls_from carries a carrid and a BLANK
* name, so it matches no line of carriers at all - and the path still
* resolves, because only the ON columns of the source are read.
  ls_from-carrid = 'AA'.
  DATA(ls_syn) = gs_mesh-carriers\_flights[ ls_from ].
  WRITE: / '  source not a row in carriers, still resolved to connid',
           ls_syn-connid.

* No matching line. The expression raises; line_exists( ) does not.
  DATA(ls_zz) = gs_mesh-carriers[ carrid = 'ZZ' ].
  IF line_exists( gs_mesh-carriers\_flights[ ls_zz ] ) = abap_false.
    WRITE: / '  line_exists( ) over ZZ     : false, no exception'.
  ENDIF.

  TRY.
      DATA(ls_bad) = gs_mesh-carriers\_flights[ ls_zz ].
      WRITE: / '  reached unexpectedly       :', ls_bad-connid.
    CATCH cx_sy_itab_line_not_found INTO DATA(lo_nf).
      WRITE: / '  same path as an expression :', lo_nf->get_text( ).
  ENDTRY.

  SKIP.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 2 - a path extension reports every follow-on line once
*&---------------------------------------------------------------------*
FORM probe_2.
  DATA: lv_books TYPE i,
        lv_agent TYPE i.

  PERFORM fill_mesh.
  WRITE: / '=== Probe 2: the path extension that deduplicates ==='.

  DATA(ls_aa) = gs_mesh-carriers[ carrid = 'AA' ].

  CLEAR lv_books.
  LOOP AT gs_mesh-carriers\_flights[ ls_aa ]\_bookings[ ]
       INTO DATA(ls_b).
    lv_books = lv_books + 1.
    WRITE: / '  booking', ls_b-bookid, 'agency', ls_b-agencyid.
  ENDLOOP.
  WRITE: / '  bookings reached           :', lv_books.

* One more hop. Three of those bookings carry agency A001.
  CLEAR lv_agent.
  LOOP AT gs_mesh-carriers\_flights[ ls_aa ]\_bookings[ ]\_agency[ ]
       INTO DATA(ls_ag).
    lv_agent = lv_agent + 1.
    WRITE: / '  agency row', ls_ag-agencyid, ls_ag-aname.
  ENDLOOP.
  WRITE: / '  agency rows reported       :', lv_agent.

  SKIP.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 3 - transitive + and *, and the source line * insists on
*&---------------------------------------------------------------------*
FORM probe_3.
  DATA: lv_plus  TYPE i,
        lv_star  TYPE i,
        ls_root  TYPE ty_org.

  PERFORM fill_mesh.
  WRITE: / '=== Probe 3: transitive + and * ==='.

* R0 is a parent value in the table but not a row of the table.
  ls_root-orgid = 'R0'.
  WRITE: / '  is R0 a row in orgs        :',
           boolc( line_exists( gs_mesh-orgs[ orgid = 'R0' ] ) ).

  CLEAR lv_plus.
  LOOP AT gs_mesh-orgs\_children+[ ls_root ] INTO DATA(ls_p).
    lv_plus = lv_plus + 1.
    WRITE: / '  + row', ls_p-orgid, 'parent', ls_p-parent.
  ENDLOOP.
  WRITE: / '  rows from +                :', lv_plus.

  CLEAR lv_star.
  LOOP AT gs_mesh-orgs\_children*[ ls_root ] INTO DATA(ls_s).
    lv_star = lv_star + 1.
    WRITE: / '  * row', ls_s-orgid, 'parent', ls_s-parent.
  ENDLOOP.
  WRITE: / '  rows from *                :', lv_star.

* Now give the hierarchy its root row and ask again.
  INSERT VALUE ty_org( orgid = 'R0' parent = space ) INTO TABLE
         gs_mesh-orgs.
  WRITE: / '  --- after inserting row R0 ---'.

  CLEAR lv_plus.
  LOOP AT gs_mesh-orgs\_children+[ ls_root ] INTO ls_p.
    lv_plus = lv_plus + 1.
  ENDLOOP.
  CLEAR lv_star.
  LOOP AT gs_mesh-orgs\_children*[ ls_root ] INTO ls_s.
    lv_star = lv_star + 1.
  ENDLOOP.
  WRITE: / '  rows from +                :', lv_plus.
  WRITE: / '  rows from *                :', lv_star.

  SKIP.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 4 - MODIFY mesh_path without TRANSPORTING
*&---------------------------------------------------------------------*
FORM probe_4.
  DATA ls_wa TYPE ty_booking.

  PERFORM fill_mesh.
  WRITE: / '=== Probe 4: the columns MODIFY will not transport ==='.

  DATA(ls_f17) = gs_mesh-flights[ carrid = 'AA' connid = '0017' ].

* Every single column of the work area differs from the stored rows.
  ls_wa = VALUE ty_booking( bookid   = '000777'
                            carrid   = 'ZZ'
                            connid   = '9999'
                            agencyid = 'A002'
                            pax      = 99 ).

  MODIFY gs_mesh-flights\_bookings[ ls_f17 ] FROM ls_wa.
  WRITE: / '  sy-subrc                   :', sy-subrc.

  LOOP AT gs_mesh-bookings INTO DATA(ls_b).
    WRITE: / '  bookid', ls_b-bookid, 'carrid', ls_b-carrid,
             'connid', ls_b-connid, 'agency', ls_b-agencyid,
             'pax', ls_b-pax.
  ENDLOOP.

* carrid and connid are in the ON condition of _bookings AND in the
* primary key of the last path node. agencyid is in the ON condition of
* a DIFFERENT association (_agency), which is not the association used
* here, so it is transported like any other payload column.
  SKIP.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 5 - one inserted line, several inserted rows
*&---------------------------------------------------------------------*
FORM probe_5.
  DATA: lv_before TYPE i,
        lv_after  TYPE i,
        lv_paths  TYPE i.

  PERFORM fill_mesh.
  WRITE: / '=== Probe 5: INSERT through a path extension ==='.

  DATA(ls_aa) = gs_mesh-carriers[ carrid = 'AA' ].

  CLEAR lv_paths.
  LOOP AT gs_mesh-carriers\_flights[ ls_aa ] INTO DATA(ls_f).
    lv_paths = lv_paths + 1.
    WRITE: / '  target flight', ls_f-carrid, ls_f-connid.
  ENDLOOP.

  lv_before = lines( gs_mesh-bookings ).
  WRITE: / '  flights the path describes :', lv_paths.
  WRITE: / '  bookings before INSERT     :', lv_before.

* One line_spec line. The square brackets of the last path extension
* must be empty - they only name the node to insert into.
  INSERT VALUE ty_booking( bookid   = '000900'
                           agencyid = 'A003'
                           pax      = 7 )
         INTO TABLE gs_mesh-carriers\_flights[ ls_aa ]\_bookings[ ].
  WRITE: / '  sy-subrc                   :', sy-subrc.

  lv_after = lines( gs_mesh-bookings ).
  WRITE: / '  bookings after INSERT      :', lv_after.
  WRITE: / '  rows actually created      :', lv_after - lv_before.

  LOOP AT gs_mesh-bookings INTO DATA(ls_n) WHERE bookid = '000900'.
    WRITE: / '  created: carrid', ls_n-carrid, 'connid', ls_n-connid,
             'agency', ls_n-agencyid, 'pax', ls_n-pax.
  ENDLOOP.

* carrid and connid were never written by this statement. They are the
* ON columns of the last association and the kernel filled them from
* the line of flights each new row belongs to.
  SKIP.
ENDFORM.

*&---------------------------------------------------------------------*
*& Probe 6 - DELETE mesh_path, the form without the word TABLE
*&---------------------------------------------------------------------*
FORM probe_6.
  DATA: lv_before TYPE i,
        lv_after  TYPE i.

  PERFORM fill_mesh.
  WRITE: / '=== Probe 6: DELETE mesh_path, no TABLE ==='.

  DATA(ls_aa) = gs_mesh-carriers[ carrid = 'AA' ].

  lv_before = lines( gs_mesh-flights ).
  WRITE: / '  flights before DELETE      :', lv_before.

* Reads like a single-row delete. Deletes every line the result
* describes.
  DELETE gs_mesh-carriers\_flights[ ls_aa ].

  lv_after = lines( gs_mesh-flights ).
  WRITE: / '  flights after DELETE       :', lv_after.
  WRITE: / '  rows removed by one stmt   :', lv_before - lv_after.

  LOOP AT gs_mesh-flights INTO DATA(ls_f).
    WRITE: / '  survivor', ls_f-carrid, ls_f-connid, ls_f-cityto.
  ENDLOOP.

* The bookings of those flights are still there. A mesh association is
* a type property, not a foreign key with a delete rule.
  WRITE: / '  bookings still in the mesh :', lines( gs_mesh-bookings ).
ENDFORM.
