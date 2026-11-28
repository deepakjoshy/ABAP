# Frontend File Services — the dialog SAP tells you not to call, the `0` that means OK in one parameter and Cancel in the next, and the authorization flag documented both ways

[The File Interface note](../File%20Interface#readme) covers the *other* file
interface: `OPEN DATASET` and friends, which read and write on the application
server. This note covers the one that reaches the user's own PC —
`CL_GUI_FRONTEND_SERVICES` and the `GUI_UPLOAD` / `GUI_DOWNLOAD` function modules
behind it. Same word, "file", and almost nothing else in common: this interface
needs a live SAP GUI session, a human in front of it, and a frontend whose
behaviour differs by platform.

It is also the single most copy-pasted block of ABAP in existence, which is why the
problems below survive: nobody reads the parameter documentation of code they
pasted from a working report.

What this note is really about:

- SAP's own documentation **tells you not to call the two dialog methods directly**
  — and names the function modules to call instead;
- the file dialog returns **three** path strings, and picking the obvious one puts
  the file in a directory chosen by whatever the user did last;
- `0` means *OK* in one `CHANGING` parameter of the open dialog and *the user
  cancelled* in the one next to it;
- the `no_auth_check` flag's value list is **inverted** between SAP's own pages —
  three texts describe it, two agree, and the one that disagrees is the one a
  modern developer reads;
- the file-size parameter is marked optional, is mandatory for binary, and raises
  an exception if you supply it for anything else;
- the exception that says "separator not allowed" **contradicts the separator
  parameter three rows above it on the same page**;
- character conversion errors are swallowed **by default**, which is the exact
  opposite of `OPEN DATASET`;
- and roughly half of the generated `EXCEPTIONS` block is documented as
  *Currently not used.*

Everything quoted below is from the SAP Help Portal pages for the four methods and
from the `GUI_DOWNLOAD` function module's own parameter documentation. Links in
[Sources](#sources).

---

## 1. Only one of the two file interfaces tells you it is in the background

The frontend interface cannot work in a background job — there is no PC. What is
worth knowing is that **the two directions report that differently**, and the
documentation says so explicitly.

`GUI_UPLOAD`, exception `NO_BATCH`:

> Raised if operation is called from inside a batch process.

`GUI_DOWNLOAD`, exception `NO_BATCH`:

> Currently not used.

So the same `no_batch = 3` line that genuinely protects your upload is dead code in
the download next to it. At function-module level the exception's short text still
reads *Front-End Function Cannot Be Executed in Background* — the FM list and the
method documentation disagree about whether it fires. Which means: do not rely on
either. Check `sy-batch` yourself before you go near the frontend.

```abap
IF sy-batch = abap_true.
  " there is no PC on the other end - use OPEN DATASET instead
  RETURN.
ENDIF.
```

This matters because the failing path is not "exception raised, handled, logged".
A frontend call in a job that nobody expected to run in the background fails in
whatever way the control framework fails, at 02:00, in a job log.

---

## 2. SAP documents the dialog methods and then tells you not to call them

Both dialog methods carry the same warning. `FILE_SAVE_DIALOG`:

> The dialog displayed is an operating system dialog and is therefore not
> scriptable. In order to guarantee scriptability, please use the function module
> `GUI_FILE_SAVE_DIALOG` instead of calling
> `CL_GUI_FRONTEND_SERVICES=>FILE_SAVE_DIALOG` directly.

`FILE_OPEN_DIALOG`, with one extra clause:

> The dialog displayed is an operating system dialog and is therefore not
> scriptable. In order to guarantee scriptability, please use the function module
> `GUI_FILE_LOAD_DIALOG` instead of calling
> `CL_GUI_FRONTEND_SERVICES=>FILE_OPEN_DIALOG` directly if multi-selection is not
> required.

Read the asymmetry: for the **save** dialog the advice is unconditional. For the
**open** dialog it holds only if you do not need multi-selection, because the function
module cannot do it. So the correct rule is not "always use the class" or "always
use the FM" — it is:

| You need | Call |
|---|---|
| A save dialog | `GUI_FILE_SAVE_DIALOG` |
| An open dialog, one file | `GUI_FILE_LOAD_DIALOG` |
| An open dialog, several files | `CL_GUI_FRONTEND_SERVICES=>FILE_OPEN_DIALOG` (no alternative) |

"Not scriptable" is not an abstract concern. It is why a GUI-scripting robot, an
eCATT script or an automated regression test hangs forever on a report that works
perfectly when a human runs it: the operating-system dialog is outside SAP GUI and
nothing in the scripting layer can see it.

---

## 3. The three parameters that are `CHANGING` and should not be

`FILE_SAVE_DIALOG` returns `filename`, `path`, `fullpath` and `user_action` as
`CHANGING`. The documentation flags this on each of them:

> This parameter should have been defined as an exporting parameter because the
> content passed to the method will be ignored.

Three consequences, in increasing order of how long they take to find:

1. **Pre-filling `filename` to suggest a default does nothing.** The default name
   belongs in `default_file_name` (save dialog) — or in `default_filename` (open
   dialog). Yes: the same concept, two sibling methods, and the underscore moves.
   There is no way to notice this except by reading both signatures.
2. **You cannot pass a constant.** `CHANGING` needs a writable variable, so these
   four cannot be inline-declared at the call either.
3. **`rc` and `user_action` on the open dialog carry the same note** — including
   the one in the next section.

`GUI_DOWNLOAD` has the mirror-image version of the same flaw on `data_tab`:

> This parameter should have been defined as an importing parameter because the
> content passed to the method will not be changed.

Harmless, but it is why a download forces you to hand over a modifiable table and
cannot be fed an expression.

---

## 4. `0` means OK in one parameter and Cancel in the one beside it

The save dialog reports what the user did in `user_action`:

> - `ACTION_OK`
>   the user specified a file name. (= 0)
> - `ACTION_CANCEL`
>   the user aborted the file dialog. (= 9)

The open dialog has `user_action` **and** `rc`:

> Return code.
> Possible values:
> - `-1`
>   the method failed
> - `0`
>   the user canceled selection of file(s)
> - `>0`
>   the user selected one or more files. In this case the number is equal to the
>   number of files selected.

So in a single call to `FILE_OPEN_DIALOG`:

| Value | In `user_action` | In `rc` |
|---|---|---|
| `0` | **OK** (`ACTION_OK`) | **user cancelled** |
| `-1` | — | the method failed |
| `9` | **cancelled** (`ACTION_CANCEL`) | 9 files selected |

Two `CHANGING` parameters of type `i`, side by side, in which `0` means the
opposite thing. And `9` is a legal file count.

The trap is not writing `IF rc = 0.` on purpose — it is that `user_action` is
**optional**, `ACTION_OK` is `0`, and `0` is also the initial value of a freshly
declared `TYPE i`. A developer who omits `user_action`, or who declares it and
reads it after a call that raised an exception before setting anything, sees `0`
and concludes the user pressed OK. Then the empty `fullpath` goes into
`GUI_DOWNLOAD`.

Two rules that cost nothing:

```abap
" always compare against the constant, never against a literal 0
IF lv_action <> cl_gui_frontend_services=>action_ok.
  RETURN.
ENDIF.

" for the OPEN dialog, the count is the reliable test
IF lv_rc < 1.          " -1 = failed, 0 = cancelled
  RETURN.
ENDIF.
```

---

## 5. The dialog gives you three strings and only one of them is a file path

From the save dialog's own parameter documentation:

`filename`:

> Name of file specified by user. This is the file name without any path
> information.

`fullpath`:

> Fully qualified of file.

(The typo is SAP's.) `filename` is a *bare* name. Pass it to `GUI_DOWNLOAD` and the
file does not fail to be written — it is written somewhere else, because of this
rule on the download's `filename` parameter:

> Name of file into which data should be stored. If no directory path is
> specified, the file will be stored in the current directory, i.e. the directory
> which was used in the last file operation that was completed (-> see note
> 622128).

The destination is therefore **a function of the user's previous file activity in
that session**. The program is deterministic; where its output lands is not. The
classic bug report is "the export sometimes goes to the wrong folder", which is
unreproducible by definition, and the user who selected `D:\exports\` in the dialog
is certain they selected `D:\exports\`.

Always pass `fullpath`. `filename` and `path` exist for display purposes — a status
message, a log entry, a confirmation popup.

---

## 6. The authorization flag whose documentation is inverted

`GUI_DOWNLOAD` can check authorization object `S_GUI` before it writes. The
parameter is called `no_auth_check`, and **three SAP texts describe it, two of which
agree with each other and one of which is the exact opposite.**

The SAP Help Portal page for the method `GUI_DOWNLOAD`:

> This option allows activating/deactivating of the check of the authorization
> object S_GUI prior to attempting to execute this operation.
> Possible values:
> - `' '`
>   check of authorization object should be deactivated
> - `'X'`
>   check of authorization object should be done prior to executing operation

The function module's own parameter documentation, same parameter:

> This parameter is transferred to the customer exit to check the access rights.
> Value range
> 'X': Switch check off
> SPACE: Keep check switched on
> Default
> SPACE

And the parameter's short text in the function module interface:

> Switch off Check for Access Rights

Two of the three — plus the parameter's *name* — say `'X'` switches the check
**off**, and the default `SPACE` leaves it **on**. The Help Portal page's value
list says the reverse. It is the Help Portal page that is wrong, and it is the
Help Portal page that a developer calling the class method will read.

Why this is worth knowing beyond trivia: somebody who reads only that page and
wants the authorization check will *set* `no_auth_check = 'X'` to get it — and
switch it off. A security control turned off by someone trying to turn it on, in a
single-character parameter, with no syntax error and no behavioural difference
until the day a user without `S_GUI` runs the report and successfully downloads.

**Do not pass this parameter at all.** The default is correct, and the default is
also the only value whose meaning both sources agree on.

Note the second clause too: *transferred to the customer exit to check the access
rights*. The check is extensible, so on a system with customer code behind
`S_GUI` the download may be refused for reasons the standard authorization trace
does not fully explain. Compare [Authorization
Checks](../Authorization%20Checks#readme) for the statement-level equivalent.

---

## 7. The size parameter that is optional, mandatory, and forbidden

`bin_filesize` on `GUI_DOWNLOAD`:

> Amount of data transferred. This information needs to be specified if the data is
> transferred in binary format.
> This parameter is optional.

Both sentences are true, and the function module's documentation explains the
mechanism:

> When creating a binary file, you must specify the file length, because the
> transfer table (single-column, type X) in the last row must not be absolutely
> valid.

A binary payload chopped into `x` rows cannot express its own length: the final row
is padded to full width. Omit `bin_filesize` and your PDF or XLSX arrives with up
to a row's worth of trailing zero bytes inside it. Some readers tolerate that;
Excel does not, and the user reports a "corrupt file".

This is the same defect class as the attachment-size parameter in
[Sending Email via BCS](../Email%20and%20BCS#readme) — a byte-table API where the
length must travel separately or be lost.

Now the other direction. Exception `FILESIZE_NOT_ALLOWED`:

> Thrown if a file size has been specified for any transfer type other than `BIN`.

So the defensive habit — "I will always pass the length, it cannot hurt" — turns
every text download into an exception. `bin_filesize` must be passed for `BIN` and
must not be passed for anything else, which is the opposite of how optional
parameters normally behave.

One more thing, from the function module documentation:

> If the parameter is set in a text download, the exception
> FILESIZE_NIT_ALLOWED is triggered.

`FILESIZE_NIT_ALLOWED`. SAP's own documentation misspells the exception name it is
telling you to handle. Which is not cosmetic, for the reason in the next section.

---

## 8. The separator exception contradicts the separator parameter on the same page

`write_field_separator` on `GUI_DOWNLOAD`:

> Indicates whether a tabulator character should be inserted between columns in the
> data transferred. This flag can be used in connection with the ASCII transfer
> types ASC, DAT and IBM. With the transfer type DAT this flag is set implicitly.

Further down the same page, exception `SEPARATOR_NOT_ALLOWED`:

> Fired if a separator has been specified for any transfer type other than `BIN`.

These cannot both be right. The parameter documentation says the separator is for
the three ASCII types; the exception documentation says specifying it for anything
other than `BIN` — i.e. for all three of those types — raises. Given that `BIN` is
unconverted binary and tab-separating binary columns is meaningless, the exception
text is almost certainly an inverted copy of the `bin_filesize` rule above it. But
"almost certainly" is not a thing to build on: pass `write_field_separator` only
with `ASC`/`IBM`, let `DAT` set it implicitly, and find out what your own release
does before relying on it. The demo prints the actual outcome rather than taking a
side.

And the name of that exception on the `GUI_UPLOAD` page is:

> `SEPARATOR_NOT_ALLOW`

No `D`. One of the two pages has it wrong, and **ABAP will not tell you which**.
As [the Function Modules note](../Function%20Modules#readme) documents, a classic
exception name that does not exist in the interface is not a runtime error — only
the extended program check mentions it. A misspelled name in your `EXCEPTIONS`
list silently never matches, the real exception falls into `OTHERS`, and your
specific handler is dead code. Copying exception names out of documentation pages
is exactly how that happens.

---

## 9. Trailing blanks: two parameters, and nobody agrees on the default

Fixed-width files are the main reason to download `ASC` at all, and padding is the
whole game.

`trunc_trailing_blanks`:

> Flag indicating whether trailing blanks should be removed from the data
> transferred. This option is only relevant for the ASCII text transfer types ASC,
> DAT and IBM.

`trunc_trailing_blanks_eol`:

> Flag indicating whether the trailing blanks in a line should be removed. This
> affects only the last column in a line.

Two separate switches: one for every column, one for the last column only. Now the
defaults. The function module's interface lists `TRUNC_TRAILING_BLANKS` with
default `SPACE` and `TRUNC_TRAILING_BLANKS_EOL` with default `'X'`. The same
function module's long text for `TRUNC_TRAILING_BLANKS` says:

> By default, possible blanks at the end of a text column are not transferred. You
> can use this parameter to change the behavior to keep the blanks. However, this
> does not include the blanks at the end of the last column. If you want to keep
> them as well, use parameter TRUNC_TRAILING_BLANKS_EOL instead.

and its value range ends with `Default 'X'`.

Default `SPACE` in the interface, default `'X'` in the prose, for the one parameter
that decides whether a fixed-width extract keeps its column alignment. The Help
Portal page for the method documents no defaults at all, so the modern OO caller
cannot even see the disagreement.

There is only one safe response, and it is cheap:

```abap
" never rely on the default for either of these
cl_gui_frontend_services=>gui_download(
  EXPORTING filename                  = lv_fullpath
            filetype                  = 'ASC'
            trunc_trailing_blanks     = space   " keep padding in all columns
            trunc_trailing_blanks_eol = space   " ...including the last one
  CHANGING  data_tab                  = lt_data ).
```

The demo in this folder writes a padded two-column table, reads the file back and
prints the length of each line, so you can see which default your system
actually applies instead of believing either page.

The same asymmetry exists on the server side, where it is *not* optional: in text
mode `TRANSFER` deletes trailing blanks of every non-string object with no switch
to stop it — see [File Interface](../File%20Interface#readme).

---

## 10. The encoding is decided by the user's SAP Logon entry, and conversion errors are ignored by default

`codepage`, on both upload and download:

> Encoding in which data should be transferred. This is the desired SAP codepage.
> If a blank is specified instead, the codepage in which the SAP GUI is
> communicating with the server is used.

and the upload page adds the sentence that makes it a real problem:

> The codepage used for the transferred data can be set in SAP Logon for each
> system entry.

Leave `codepage` empty — as every pasted snippet does — and the bytes in the file
are chosen by a setting in the users own SAP Logon entry. Two users run the same
report, hand the files to the same downstream parser, and one of them breaks. There
is nothing in the ABAP to look at.

Then this, from the `GUI_DOWNLOAD` function module's `ignore_cerr` documentation:

> If a character cannot be converted correctly and must be represented by the
> replacement character, no exception is triggered.
> Default
> ABAP_TRUE

**Conversion failure is silent by default**, and `replacement` defaults to `'#'`.
A customer name with a character outside the target codepage arrives with a `#` in
it, the download reports success, and the data is wrong in the file only. This is
the precise inverse of the server-side interface, where you have to *ask* for that
behaviour with `IGNORING CONVERSION ERRORS` — again, [File
Interface](../File%20Interface#readme).

`write_bom` has the matching gotcha:

> If this flag is set to ABAP_TRUE, a byte order mark will be added to the data
> transferred to the GUI if the data is encoded in Unicode, i.e. UTF-8 or UTF-16
> Big Endian/Little Endian.

Conditional. Set `write_bom = abap_true` without setting `codepage` and you may get
no BOM at all, because the frontend's codepage is not necessarily Unicode. The BOM
is what makes Excel open a UTF-8 CSV correctly, so this is the usual cause of
"the accented characters are broken when I double-click it".

The complete, correct chain — which almost nobody writes — is in the documentation
too:

> You can determine the desired codepage interactively, if the parameter
> with_encoding of method file_save_dialog is set by cl_gui_frontend_services.

That is: `with_encoding = abap_true` on the dialog, take `file_encoding` back out
of it, pass it as `codepage` to the download. For a fixed target, derive the
codepage with `CL_ABAP_CODEPAGE` or the function module
`SCP_CODEPAGE_BY_EXTERNAL_NAME` rather than hard-coding the number — see
[Byte Strings & Code Page Conversion](../Byte%20Strings#readme).

---

## 11. Half of the generated `EXCEPTIONS` block is documented as unused

When ADT or SE37 generates the call, you get the full exception list. Here is what
the documentation says about some of it:

| Exception | `GUI_DOWNLOAD` | `GUI_UPLOAD` |
|---|---|---|
| `NO_BATCH` | *Currently not used.* | Raised inside a batch process |
| `ERROR_NO_GUI` | *Currently not used.* | *Currently not used.* |
| `NOT_SUPPORTED_BY_GUI` | *Currently not used.* | *Currently not used.* |
| `FILE_NOT_FOUND` | *Currently not used.* | — |
| `FILE_READ_ERROR` | — | *Currently not used.* |
| `DP_OUT_OF_MEMORY` | *Currently not used.* | *Currently not used.* |
| `DP_TIMEOUT` | *Currently not used.* | *Currently not used.* |
| `DISK_FULL` | Not enough space on the client | *Currently not used.* |

`NOT_SUPPORTED_BY_GUI` *is* used by both dialog methods —

> Thrown if neither Windows nor Java nor Web GUI is being used.

— but not by the transfer methods. So the handler everyone writes for "wrong
frontend" sits on the wrong call.

Two more that matter because the name lies:

- **`ACCESS_DENIED` means two different things in the two directions.** On
  `GUI_DOWNLOAD`: *Raised if user declines overwrite of existing file.* On
  `GUI_UPLOAD`: *Thrown if the user has no access to the specified file.* A shared
  error-handling routine that maps `access_denied` to "authorization problem"
  reports an authorization failure when the user simply clicked **No** in the
  overwrite prompt (`confirm_overwrite = 'X'`).
- **A missing file on upload is `FILE_OPEN_ERROR`**, not `FILE_NOT_FOUND`
  (unused on download) and not `FILE_READ_ERROR` (*Currently not used.*):
  > If the specified file does not exist, `FILE_OPEN_ERROR` is fired.

---

## 12. The upload side: `read_by_line` keeps the line break

> Indicates whether one line in the data table should correspond to one line in the
> file. The data table may only have one column. Carriage return and line feed
> characters at the end of a line are not removed if this option is activated.

Two things in one paragraph:

- **one column only** — `read_by_line` with a structured target is a different
  failure from the one you are debugging;
- **the line break stays in the data.** Every line of a Windows file arrives with a
  trailing `CR` (and the `LF`). A comparison against `'ABC'` is then false,
  `strlen( )` is 5 for a three-character line, and a `CASE` on the last field of a
  CSV never matches any `WHEN`. The character is invisible in the debugger and in
  `WRITE`.

```abap
" strip what read_by_line deliberately kept
REPLACE ALL OCCURRENCES OF cl_abap_char_utilities=>cr_lf IN TABLE lt_lines WITH ``.
```

Also on the upload side:

- `filename` — *This path can be either absolute or relative. Environment
  variables are not allowed in the path*. So a path containing a Windows
  environment variable does not resolve; it is taken literally.
- `virus_scan_profile` — *Group of scanners to use for checking the uploaded file*.
  Exists on upload only, and `UNKNOWN_ERROR` is documented as covering errors
  *during the scanning of the data for viruses*, so a scanner verdict surfaces as a
  generic failure.
- `filelength` — *Number of bytes transferred from the client. The size of headers
  if applicable are not included in the file length.*

---

## 13. Where the file lands, and how long it stays there

The current SAP Help Portal page for `GUI_DOWNLOAD` adds a section the older
mirrors do not carry, and it is worth knowing before you choose a directory. In
summary (paraphrased — see [Sources](#sources)):

- there are three directory-returning methods — `GET_TEMP_DIRECTORY`,
  `GET_SAPGUI_WORKDIR` and `GET_UPLOAD_DOWNLOAD_PATH` — and the lifetime of your
  file depends on which one you used;
- in **SAP GUI for Windows**, files in the temp directory are deleted when SAP GUI
  closes, and the other two methods return the same *Documents* path;
- in **SAP GUI for Java**, the three differ: temp files go when the connection
  closes, work-directory files only if the document was opened by an ABAP call, and
  the downloads folder is never cleaned automatically;
- in **SAP GUI for HTML**, downloaded files live in the browser's local storage
  until the user explicitly transfers them to the local file system.

That last point breaks a common pattern outright: download a file and then call
`CL_GUI_FRONTEND_SERVICES=>EXECUTE` to open it in Excel. In the Web GUI there is no
path for `EXECUTE` to open, because the file was never written to a filesystem. The
report works for every SAP GUI for Windows user and fails for the one on the Web
GUI — and the `GUI_REFUSE_FILETRANSFER` and `FILE_WRITE_ERROR` exceptions both
exist specifically for Web GUI failures. `FILE_WRITE_ERROR`:

> This exception is fired if an error occurred while writing the file in the Web
> GUI.

Use the temp directory for anything you are about to hand to another application,
and the download path for anything the user is meant to keep.

---

## 14. None of this exists in ABAP Cloud

`CL_GUI_FRONTEND_SERVICES` is a classic SAP GUI API. In ABAP for Cloud Development
there is no presentation server to talk to — file exchange is HTTP, OData or the
RAP service layer. See [ABAP Language
Versions](../ABAP%20Language%20Versions#readme) for how the restriction is enforced
(the language version is metadata on the repository object, so the same source is
valid or invalid depending on which package it lives in).

If the requirement is "user downloads a spreadsheet", the greenfield answer is a
Fiori/UI5 download against a backend service — which this repo already covers in
[Excel Operations](../Excel%20Operations) — not this class.

---

## Cheat sheet

| Situation | Do this |
|---|---|
| Any frontend call | check `sy-batch` first; `NO_BATCH` is documented as unused on download |
| Save dialog | call `GUI_FILE_SAVE_DIALOG` (SAP's own advice), not the class method |
| Open dialog, one file | `GUI_FILE_LOAD_DIALOG` |
| Open dialog, many files | `FILE_OPEN_DIALOG` — the only option |
| Default file name | `default_file_name` (save) / `default_filename` (open), never by pre-filling `filename` |
| Checking the user pressed OK | `<> cl_gui_frontend_services=>action_ok`, never `= 0` |
| Open dialog result | `IF rc < 1` — `0` is *cancelled* here, `-1` is *failed* |
| Passing the path to the download | `fullpath`, never `filename` |
| `no_auth_check` | do not pass it; the default keeps the `S_GUI` check on |
| Binary download | `bin_filesize` is mandatory |
| Text download | `bin_filesize` must be absent, or `FILESIZE_NOT_ALLOWED` |
| Fixed-width output | pass both `trunc_trailing_blanks` and `trunc_trailing_blanks_eol` explicitly |
| Any encoding requirement | pass `codepage` explicitly; `ignore_cerr` defaults to *ignore* |
| UTF-8 for Excel | `codepage` = UTF-8 **and** `write_bom = abap_true` |
| Reading a Windows text file | `read_by_line` keeps `CR`/`LF` — strip them |
| Missing file on upload | catch `FILE_OPEN_ERROR` |
| Copying exception names | retype them from the interface, not from a doc page |

## Sources

- [`GUI_DOWNLOAD` (method)](https://help.sap.com/saphelp_snc700_ehp01/helpdata/en/c7/5ab8ec178c44a8aacd1dcac3460db8/content.htm)
- [`GUI_DOWNLOAD` (current Help Portal rendering, incl. the directory-lifetime section)](https://help.sap.com/docs/SAP_NETWEAVER_AS_ABAP_FOR_SOH_740/5a005e044eef436f8b27bbd3f73a3cfc/c75ab8ec178c44a8aacd1dcac3460db8.html)
- [`GUI_UPLOAD` (method)](https://help.sap.com/saphelp_em92/helpdata/en/1d/ac0155370648569fe843170e07c4da/content.htm)
- [`FILE_SAVE_DIALOG`](https://help.sap.com/saphelp_em92/helpdata/en/d0/0754b08a6947c19ce3f43add7696cb/content.htm)
- [`FILE_OPEN_DIALOG`](https://help.sap.com/saphelp_aii710/helpdata/en/dd/66b1a76d7044ff8fd46c04fdaec220/content.htm)
- `GUI_DOWNLOAD` function module interface and parameter documentation — SE37 in
  your own system. The `NO_AUTH_CHECK`, `IGNORE_CERR` and `TRUNC_TRAILING_BLANKS`
  texts and defaults quoted above come from there, not from the method page.
- SAP Notes referenced by the documentation itself: 622128 (current directory),
  922128 (environment variables in paths), 991104 (file filter string format),
  1073779 (frontend up/download codepage)

Runnable demo: [`ydj_frontend_file_demo.abap`](ydj_frontend_file_demo.abap)
