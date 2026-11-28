*&---------------------------------------------------------------------*
*& Report YDJ_FRONTEND_FILE_DEMO
*&---------------------------------------------------------------------*
*& Frontend file services (CL_GUI_FRONTEND_SERVICES) - the parameters
*& that do not mean what their name says, and the two defaults SAP
*& documents twice with different values.
*&
*& Needs a real SAP GUI session. There is no PC on the other end of a
*& background job, so every probe below is guarded.
*&
*&   1. ENVIRONMENT -> sy-batch, and the ACTUAL length of a selection
*&                     screen file field (the API takes a STRING, the
*&                     screen field does not). Measured, not asserted.
*&   2. DIALOG      -> FILE_SAVE_DIALOG returns three path strings and
*&                     a user_action. A sentinel is written into all
*&                     three path parameters BEFORE the call: the
*&                     dialog never offers it as the default name,
*&                     which is the documented "the content passed to
*&                     the method will be ignored", and if it is still
*&                     there afterwards the method did not write that
*&                     parameter at all. ACTION_OK = 0 is printed next
*&                     to ACTION_CANCEL = 9.
*&   3. OPEN RC     -> FILE_OPEN_DIALOG returns rc AND user_action, in
*&                     which the value 0 means the OPPOSITE thing
*&                     (rc 0 = cancelled, ACTION_OK = 0 = pressed OK).
*&   4. FILESIZE    -> bin_filesize on a TEXT download is documented to
*&                     raise FILESIZE_NOT_ALLOWED. Probed.
*&   5. SEPARATOR   -> write_field_separator is documented as valid for
*&                     ASC, and the SEPARATOR_NOT_ALLOWED exception on
*&                     the SAME page says anything other than BIN
*&                     raises. Both cannot be true - this prints which
*&                     one your release implements.
*&   6. PADDING     -> downloads the same padded table twice, once with
*&                     no trailing-blank parameters and once with both
*&                     set explicitly to SPACE, reads each file back
*&                     and prints the line lengths. The FM interface
*&                     says TRUNC_TRAILING_BLANKS defaults to SPACE,
*&                     the FM long text says 'X'. This decides it on
*&                     YOUR system.
*&   7. LINE BREAK  -> read_by_line is documented to KEEP the CR/LF, so
*&                     the uploaded line is longer than its content.
*&                     Prints the length and the final character code.
*&
*& Writes up to two files to the path you choose and does NOT delete
*& them (FILE_DELETE is not used here on purpose - one unverified
*& signature is one too many for a demo about documentation defects).
*& No database access of any kind. Nothing is written unless you tick
*& the checkbox, which is off by default.
*&
*& Docs: https://help.sap.com/saphelp_snc700_ehp01/helpdata/en/c7/5ab8ec178c44a8aacd1dcac3460db8/content.htm
*&       https://help.sap.com/saphelp_em92/helpdata/en/1d/ac0155370648569fe843170e07c4da/content.htm
*&       https://help.sap.com/saphelp_em92/helpdata/en/d0/0754b08a6947c19ce3f43add7696cb/content.htm
*&       https://help.sap.com/saphelp_aii710/helpdata/en/dd/66b1a76d7044ff8fd46c04fdaec220/content.htm
*&---------------------------------------------------------------------*
REPORT ydj_frontend_file_demo.

TYPES: BEGIN OF ty_pad,
         col1 TYPE c LENGTH 10,
         col2 TYPE c LENGTH 10,
       END OF ty_pad.

CONSTANTS gc_sentinel TYPE c LENGTH 20 VALUE 'SENTINEL-NOT-CLEARED'.

DATA gt_pad    TYPE STANDARD TABLE OF ty_pad WITH EMPTY KEY.
DATA gt_back   TYPE STANDARD TABLE OF string WITH EMPTY KEY.
DATA gt_dialog TYPE STANDARD TABLE OF string WITH EMPTY KEY.

SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME.
PARAMETERS p_file  TYPE localfile LOWER CASE.
PARAMETERS p_write AS CHECKBOX DEFAULT ' '.
SELECTION-SCREEN END OF BLOCK b1.

*----------------------------------------------------------------------*
* 2. The save dialog, on F4. Everything it reports is collected here
*    and printed in the list, because an F4 handler cannot WRITE.
*----------------------------------------------------------------------*
AT SELECTION-SCREEN ON VALUE-REQUEST FOR p_file.

  DATA lv_filename TYPE string.
  DATA lv_path     TYPE string.
  DATA lv_fullpath TYPE string.
  DATA lv_action   TYPE i.
  DATA lv_encoding TYPE abap_encoding.

* All three path parameters are CHANGING, and all three are
* documented as "the content passed to the method will be ignored".
* So the sentinel below is NOT offered as the default file name in the
* dialog - default_file_name is. Whether the sentinel is still there
* after the call tells you something the documentation does not: that
* the method wrote the parameter, or did not.
  lv_filename = gc_sentinel.
  lv_path     = gc_sentinel.
  lv_fullpath = gc_sentinel.

  cl_gui_frontend_services=>file_save_dialog(
    EXPORTING  window_title        = 'YDJ frontend file demo'
               default_extension   = 'txt'
               default_file_name   = 'ydj_frontend_demo.txt'
               with_encoding       = abap_true
               prompt_on_overwrite = abap_false
    CHANGING   filename            = lv_filename
               path                = lv_path
               fullpath            = lv_fullpath
               user_action         = lv_action
               file_encoding       = lv_encoding
    EXCEPTIONS cntl_error           = 1
               error_no_gui         = 2
               not_supported_by_gui = 3
               OTHERS               = 4 ).

  APPEND |save_dialog sy-subrc ...... { sy-subrc }| TO gt_dialog.
  APPEND |user_action ............... { lv_action }| TO gt_dialog.
  APPEND |filename .................. { lv_filename }| TO gt_dialog.
  APPEND |path ...................... { lv_path }| TO gt_dialog.
  APPEND |fullpath .................. { lv_fullpath }| TO gt_dialog.
  APPEND |file_encoding ............. { lv_encoding }| TO gt_dialog.

  IF lv_filename = gc_sentinel.
    APPEND |sentinel still in filename - method did not write it| TO gt_dialog.
    APPEND |so do not read these after a cancel or an exception| TO gt_dialog.
  ENDIF.

* fullpath, never filename: a bare file name lands in "the directory
* which was used in the last file operation that was completed".
  IF lv_action = cl_gui_frontend_services=>action_ok.
    p_file = lv_fullpath.
  ENDIF.

START-OF-SELECTION.

*----------------------------------------------------------------------*
* 1. Environment. Both numbers are measured on this system, not quoted.
*----------------------------------------------------------------------*
  DATA lv_len_c TYPE i.
  DATA lv_len_b TYPE i.

  DESCRIBE FIELD p_file LENGTH lv_len_c IN CHARACTER MODE.
  DESCRIBE FIELD p_file LENGTH lv_len_b IN BYTE MODE.

  WRITE: / '1. Environment'.
  WRITE: / '   sy-batch ...................', sy-batch.
  WRITE: / '   p_file length (chars) ......', lv_len_c.
  WRITE: / '   p_file length (bytes) ......', lv_len_b.
  WRITE: / '   The API parameter is TYPE STRING; this screen field is'.
  WRITE: / '   not. A longer path is cut here, before any API sees it.'.

  IF sy-batch = abap_true.
    WRITE: / '   Running in the background - no frontend. Stopping.'.
    RETURN.
  ENDIF.

  SKIP.

*----------------------------------------------------------------------*
* 2 + 3. The two return codes in which 0 means opposite things.
*----------------------------------------------------------------------*
  WRITE: / '2. user_action constants and the open-dialog rc'.
  WRITE: /   '   ACTION_OK ..................',
             cl_gui_frontend_services=>action_ok.
  WRITE: /   '   ACTION_CANCEL ..............',
             cl_gui_frontend_services=>action_cancel.
  WRITE: / '   FILE_OPEN_DIALOG rc: -1 = method failed,'.
  WRITE: / '                         0 = user CANCELLED,'.
  WRITE: / '                        >0 = number of files selected.'.
  WRITE: / '   So rc = 0 and user_action = 0 are opposite verdicts,'.
  WRITE: / '   and rc = 9 is a file count while action 9 is a cancel.'.

  IF gt_dialog IS NOT INITIAL.
    SKIP.
    WRITE: / '3. What FILE_SAVE_DIALOG reported on F4'.
    LOOP AT gt_dialog INTO DATA(lv_line_dlg).
      WRITE: / '  ', lv_line_dlg.
    ENDLOOP.
  ENDIF.

  IF p_write <> abap_true OR p_file IS INITIAL.
    SKIP.
    WRITE: / 'Transfer probes skipped: tick the checkbox and supply a'.
    WRITE: / 'file path (F4 opens the save dialog) to run 4 to 7.'.
    RETURN.
  ENDIF.

* Two padded rows. col1 and col2 are both CHAR 10 holding 2 characters,
* so every row is 20 characters of which 16 are trailing blanks.
  gt_pad = VALUE #( ( col1 = 'AB' col2 = 'CD' )
                    ( col1 = 'EF' col2 = 'GH' ) ).

  DATA lv_target TYPE string.
  DATA lv_second TYPE string.

  lv_target = p_file.
  lv_second = |{ p_file }.explicit|.

*----------------------------------------------------------------------*
* 4. bin_filesize on a TEXT download.
*    Documented: "Thrown if a file size has been specified for any
*    transfer type other than BIN." The FM long text calls the same
*    exception FILESIZE_NIT_ALLOWED - a typo in the documentation, and
*    a misspelled name in an EXCEPTIONS list never matches anything.
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '4. bin_filesize with filetype ASC'.

  cl_gui_frontend_services=>gui_download(
    EXPORTING  filename             = lv_target
               filetype             = 'ASC'
               bin_filesize         = 40
    CHANGING   data_tab             = gt_pad
    EXCEPTIONS filesize_not_allowed = 1
               invalid_type         = 2
               no_authority         = 3
               access_denied        = 4
               OTHERS               = 99 ).

  CASE sy-subrc.
    WHEN 0.
      WRITE: / '   sy-subrc = 0 - accepted, no exception raised.'.
    WHEN 1.
      WRITE: / '   FILESIZE_NOT_ALLOWED - as documented.'.
    WHEN OTHERS.
      WRITE: / '   other outcome, sy-subrc =', sy-subrc.
  ENDCASE.

*----------------------------------------------------------------------*
* 5. write_field_separator with filetype ASC.
*    The parameter doc says ASC/DAT/IBM. The exception doc on the same
*    page says anything other than BIN raises. This prints which text
*    the kernel agrees with instead of guessing.
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '5. write_field_separator with filetype ASC'.

  cl_gui_frontend_services=>gui_download(
    EXPORTING  filename              = lv_target
               filetype              = 'ASC'
               write_field_separator = 'X'
    CHANGING   data_tab              = gt_pad
    EXCEPTIONS separator_not_allowed = 1
               invalid_type          = 2
               no_authority          = 3
               access_denied         = 4
               OTHERS                = 99 ).

  CASE sy-subrc.
    WHEN 0.
      WRITE: / '   sy-subrc = 0 - the parameter documentation wins:'.
      WRITE: / '   a tab separator IS allowed with ASC.'.
    WHEN 1.
      WRITE: / '   SEPARATOR_NOT_ALLOWED - the exception text wins.'.
    WHEN OTHERS.
      WRITE: / '   other outcome, sy-subrc =', sy-subrc.
  ENDCASE.

*----------------------------------------------------------------------*
* 6. The disputed default.
*    Each row of gt_pad is 20 characters: 2 + 8 blanks, 2 + 8 blanks.
*    If trailing blanks are kept, a line is 20 characters plus the
*    line break. If they are removed, it is 4 plus the line break.
*    Download A passes NO trailing-blank parameter at all, download B
*    sets both to SPACE (= keep). Comparing the two line lengths
*    settles what the default really is on this release.
*----------------------------------------------------------------------*
  DATA lv_flen   TYPE i.
  DATA lv_strlen TYPE i.
  DATA lv_tail   TYPE c LENGTH 1.
  DATA lv_crlf   TYPE c LENGTH 2.
  DATA lv_cr     TYPE c LENGTH 1.

  lv_crlf = cl_abap_char_utilities=>cr_lf.
  lv_cr   = lv_crlf(1).

  SKIP.
  WRITE: / '6. Trailing blanks - default versus explicit'.

* --- A: nothing passed -------------------------------------------------
  cl_gui_frontend_services=>gui_download(
    EXPORTING  filename      = lv_target
               filetype      = 'ASC'
    CHANGING   data_tab      = gt_pad
    EXCEPTIONS no_authority  = 1
               access_denied = 2
               OTHERS        = 99 ).

  IF sy-subrc <> 0.
    WRITE: / '   download A failed, sy-subrc =', sy-subrc.
    RETURN.
  ENDIF.

  CLEAR gt_back.
  cl_gui_frontend_services=>gui_upload(
    EXPORTING  filename        = lv_target
               filetype        = 'ASC'
               read_by_line    = 'X'
    IMPORTING  filelength      = lv_flen
    CHANGING   data_tab        = gt_back
    EXCEPTIONS file_open_error = 1
               OTHERS          = 99 ).

  IF sy-subrc = 0.
    WRITE: / '   A: no trunc parameter passed. filelength =', lv_flen.
    LOOP AT gt_back INTO DATA(lv_line_a).
      lv_strlen = strlen( lv_line_a ).
      WRITE: / '      line', sy-tabix, 'length', lv_strlen.
    ENDLOOP.
  ELSE.
    WRITE: / '   A: read back failed, sy-subrc =', sy-subrc.
  ENDIF.

* --- B: both switches set to SPACE, i.e. keep the padding -------------
  cl_gui_frontend_services=>gui_download(
    EXPORTING  filename                  = lv_second
               filetype                  = 'ASC'
               trunc_trailing_blanks     = space
               trunc_trailing_blanks_eol = space
    CHANGING   data_tab                  = gt_pad
    EXCEPTIONS no_authority              = 1
               access_denied             = 2
               OTHERS                    = 99 ).

  IF sy-subrc = 0.
    CLEAR gt_back.
    cl_gui_frontend_services=>gui_upload(
      EXPORTING  filename        = lv_second
                 filetype        = 'ASC'
                 read_by_line    = 'X'
      IMPORTING  filelength      = lv_flen
      CHANGING   data_tab        = gt_back
      EXCEPTIONS file_open_error = 1
                 OTHERS          = 99 ).

    IF sy-subrc = 0.
      WRITE: / '   B: both set to SPACE. filelength =', lv_flen.
      LOOP AT gt_back INTO DATA(lv_line_b).
        lv_strlen = strlen( lv_line_b ).
        WRITE: / '      line', sy-tabix, 'length', lv_strlen.
      ENDLOOP.
    ENDIF.
  ELSE.
    WRITE: / '   B: download failed, sy-subrc =', sy-subrc.
  ENDIF.

  WRITE: / '   Equal lengths mean the default already keeps padding;'.
  WRITE: / '   different lengths mean the default trims it. One of'.
  WRITE: / '   the two SAP texts is wrong either way.'.

*----------------------------------------------------------------------*
* 7. read_by_line keeps the line break.
*    Documented: "Carriage return and line feed characters at the end
*    of a line are not removed if this option is activated." gt_back
*    still holds the last file read above.
*----------------------------------------------------------------------*
  SKIP.
  WRITE: / '7. What read_by_line leaves at the end of a line'.

  LOOP AT gt_back INTO DATA(lv_line_t).
    lv_strlen = strlen( lv_line_t ).
    IF lv_strlen = 0.
      WRITE: / '      line', sy-tabix, 'is empty'.
      CONTINUE.
    ENDIF.
    lv_tail = substring( val = lv_line_t
                         off = lv_strlen - 1
                         len = 1 ).
    IF lv_tail = lv_cr.
      WRITE: / '      line', sy-tabix, 'ends with CR, length',
               lv_strlen.
    ELSEIF lv_tail = cl_abap_char_utilities=>newline.
      WRITE: / '      line', sy-tabix, 'ends with LF, length',
               lv_strlen.
    ELSE.
      WRITE: / '      line', sy-tabix, 'ends with content, length',
               lv_strlen.
    ENDIF.
  ENDLOOP.

  WRITE: / '   A line that ends with CR or LF is longer than what it'.
  WRITE: / '   displays, so an equality test against the visible text'.
  WRITE: / '   fails and the character is invisible in the debugger.'.

  SKIP.
  WRITE: / 'Files written (not deleted):'.
  WRITE: / '  ', lv_target.
  WRITE: / '  ', lv_second.
