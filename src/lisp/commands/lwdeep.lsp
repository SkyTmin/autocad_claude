;;; LWDEEP 2.0 - edit color and lineweight in a selection and its nested blocks.
;;; AutoCAD / Civil 3D for Windows (2021+). Use APPLOAD, then run LWDEEP.
;;; Block definitions are shared. Editing one updates the geometry of its inserts.

(vl-load-com)

;; Keep this source ASCII. Build Russian strings for the active LISP engine.
(defun lwd:prompt-encoding (/ sample page)
  (setq sample (vl-catch-all-apply 'chr '(1040))
        page (getvar "SYSCODEPAGE"))
  (cond
    ((and (eq (type sample) 'STR) (= (ascii sample) 1040)) 'unicode)
    ((and page (member (strcase page) '("ANSI_1251" "CP1251"))) 'cp1251)
  )
)

(setq lwd:*prompt-encoding* (lwd:prompt-encoding))

;; Russian transliteration. Text between vertical bars is emitted verbatim.
(defun lwd:ru (text / letters pos char letter code literal out)
  (setq letters
    '(("a" . 1072) ("b" . 1073) ("v" . 1074) ("g" . 1075) ("d" . 1076)
      ("e" . 1077) ("yo" . 1105) ("zh" . 1078) ("z" . 1079) ("i" . 1080)
      ("j" . 1081) ("k" . 1082) ("l" . 1083) ("m" . 1084) ("n" . 1085)
      ("o" . 1086) ("p" . 1087) ("r" . 1088) ("s" . 1089) ("t" . 1090)
      ("u" . 1091) ("f" . 1092) ("x" . 1093) ("c" . 1094) ("ch" . 1095)
      ("sh" . 1096) ("shch" . 1097) ("~" . 1098) ("y" . 1099) ("'" . 1100) ("q" . 1101)
      ("yu" . 1102) ("ya" . 1103))
    pos 1)
  (while (<= pos (strlen text))
    (setq char (substr text pos 1))
    (cond
      ((= char "|") (setq literal (not literal) pos (1+ pos)))
      ((and lwd:*prompt-encoding* (not literal)
            (or (setq letter (assoc (strcase (substr text pos 4) T) letters))
                (setq letter (assoc (strcase (substr text pos 2) T) letters))
                (setq letter (assoc (strcase char T) letters))))
       (setq code (cdr letter))
       (if (/= char (strcase char T))
         (setq code (if (= code 1105) 1025 (- code 32))))
       (if (eq lwd:*prompt-encoding* 'cp1251)
         (setq code
           (cond ((= code 1105) 184) ((= code 1025) 168) (T (- code 848)))))
       (setq out (cons code out) pos (+ pos (strlen (car letter)))))
      (T (setq out (cons (ascii char) out) pos (1+ pos)))
    )
  )
  (vl-list->string (reverse out))
)

(defun lwd:cancelled-p (message)
  (and message
       (wcmatch (strcase message)
         (lwd:ru "|*CANCEL*,*QUIT*,*BREAK*,|*OTMEN*,*PRERV*")))
)

(defun lwd:call (method arguments / result)
  (setq result (vl-catch-all-apply method arguments))
  (if (and (vl-catch-all-error-p result)
           (lwd:cancelled-p (vl-catch-all-error-message result)))
    (exit))
  result
)

(defun lwd:value (method arguments / result)
  (setq result (lwd:call method arguments))
  (cond
    ((vl-catch-all-error-p result) nil)
    ((eq (type result) 'VARIANT) (vlax-variant-value result))
    (T result)
  )
)

(defun lwd:true-p (value)
  (or (eq value T) (equal value :vlax-true))
)

(defun lwd:ask-mode (/ mode)
  (while
    (not
      (member
        (setq mode
          (getint
            (lwd:ru "\nChto menyat'? [1 = Cvet / 2 = Ves linij / 3 = Cvet i ves] <1>: ")))
        '(nil 1 2 3)))
    (prompt (lwd:ru "\nVvedi 1, 2 ili 3.")))
  (if mode mode 1)
)

(defun lwd:parse-aci (text / index)
  (setq text (strcase (vl-string-trim " \t" text)))
  (cond
    ((member text (list "BYLAYER" (lwd:ru "PO SLOYU") (lwd:ru "POSLOYU"))) 256)
    ((member text (list "BYBLOCK" (lwd:ru "PO BLOKU") (lwd:ru "POBLOKU"))) 0)
    ((and (<= 1 (strlen text) 3)
          (not (wcmatch text "*[~0-9]*"))
          (<= (setq index (atoi text)) 256))
     index)
  )
)

(defun lwd:ask-color (/ text index done color)
  (while (not done)
    (setq text
      (getstring T
        (lwd:ru "\nCvet [|ACI| 1-255 / 0 Po bloku / 256 Po sloyu] <Palitra>: ")))
    (cond
      ((or (null text) (= (vl-string-trim " \t" text) ""))
       (setq done T color (acad_truecolordlg '(62 . 7) T)))
      ((setq index (lwd:parse-aci text))
       (setq done T color (list (cons 62 index))))
      (T (prompt (lwd:ru "\nVvedi nomer ot 0 do 256 ili nazhmi |Enter| dlya palitry.")))
    )
  )
  color
)

(defun lwd:parse-weight (text / number hundredths)
  (setq text (if text (strcase (vl-string-trim " \t" text)) ""))
  (cond
    ((= text "") 0)
    ((member text (list "-1" "BYLAYER" (lwd:ru "PO SLOYU") (lwd:ru "POSLOYU"))) -1)
    ((member text (list "-2" "BYBLOCK" (lwd:ru "PO BLOKU") (lwd:ru "POBLOKU"))) -2)
    ((member text (list "-3" "DEFAULT" (lwd:ru "PO UMOLCHANIYU") (lwd:ru "POUMOLCHANIYU"))) -3)
    ((and (setq number (distof (vl-string-translate "," "." text) 2))
          (<= 0.0 number 2.11))
     (setq number (* 100.0 number) hundredths (fix (+ number 0.5)))
     (if (and (<= (abs (- number hundredths)) 0.000001)
              (member hundredths
                '(0 5 9 13 15 18 20 25 30 35 40 50 53 60 70 80
                  90 100 106 120 140 158 200 211)))
       hundredths))
  )
)

(defun lwd:ask-weight (/ value)
  (while
    (null
      (setq value
        (lwd:parse-weight
          (getstring T
            (lwd:ru "\nVes v mm [-1 Po sloyu / -2 Po bloku / -3 Po umolchaniyu] <0,00>: ")))))
    (prompt (lwd:ru "\nVvedi standartnyj ves |AutoCAD|, naprimer 0,00, 0,15 ili 0,25.")))
  value
)

;; The lwd- variables used by the editing helpers are local to c:LWDEEP.
(defun lwd:make-color (acad spec / rgb book separator result)
  (setq lwd-color-index (cdr (assoc 62 spec))
        rgb (cdr (assoc 420 spec))
        book (cdr (assoc 430 spec))
        lwd-color-object
          (lwd:value 'vla-GetInterfaceObject
            (list acad (strcat "AutoCAD.AcCmColor." (substr (getvar "ACADVER") 1 2)))))
  (and lwd-color-object
       (progn
         (if rgb
           (progn
             (setq lwd-color-rgb
               (list (logand (lsh rgb -16) 255) (logand (lsh rgb -8) 255) (logand rgb 255)))
             (setq result (lwd:call 'vla-SetRGB (cons lwd-color-object lwd-color-rgb)))
             (if (and book (not (vl-catch-all-error-p result))
                      (setq separator (vl-string-search "$" book)))
               (setq lwd-color-book (substr book 1 separator)
                     lwd-color-name (substr book (+ separator 2))
                     result (lwd:call 'vla-SetNames
                              (list lwd-color-object lwd-color-name lwd-color-book)))))
           (setq result (lwd:call 'vla-put-ColorIndex (list lwd-color-object lwd-color-index))))
         (not (vl-catch-all-error-p result)))
       (setq lwd-color-method (lwd:value 'vla-get-ColorMethod (list lwd-color-object))))
)

(defun lwd:color-differs (old / same book)
  (if (eq (type old) 'VLA-OBJECT)
    (progn
      (setq same
        (and (equal lwd-color-method (lwd:value 'vla-get-ColorMethod (list old)))
             (if lwd-color-rgb
               (and (equal lwd-color-rgb
                      (list (lwd:value 'vla-get-Red (list old))
                            (lwd:value 'vla-get-Green (list old))
                            (lwd:value 'vla-get-Blue (list old))))
                    (progn
                      (setq book (lwd:value 'vla-get-BookName (list old)))
                      (if lwd-color-book
                        (and (equal book lwd-color-book)
                             (equal lwd-color-name (lwd:value 'vla-get-ColorName (list old))))
                        (member book '(nil "")))))
               (equal lwd-color-index (lwd:value 'vla-get-ColorIndex (list old))))))
      (vl-catch-all-apply 'vlax-release-object (list old))))
  (not same)
)

(defun lwd:unlock (entity / name layer)
  (and (setq name (lwd:value 'vla-get-Layer (list entity)))
       (setq layer (lwd:value 'vla-Item (list lwd-layers name)))
       (lwd:true-p (lwd:value 'vla-get-Lock (list layer)))
       (progn
         (setq lwd-unlocked (cons layer lwd-unlocked))
         (not (vl-catch-all-error-p
                (lwd:call 'vla-put-Lock (list layer :vlax-false))))))
)

(defun lwd:write (entity method arguments / result failed)
  (setq result (lwd:call method arguments)
        failed (or (vl-catch-all-error-p result) (and (eq method 'entmod) (not result))))
  (if (and failed (lwd:unlock entity))
    (setq result (lwd:call method arguments)
          failed (or (vl-catch-all-error-p result) (and (eq method 'entmod) (not result)))))
  (if failed
    (progn (setq lwd-issues (1+ lwd-issues)) nil)
    T)
)

(defun lwd:number-property (entity property target / old)
  (setq old (lwd:value 'vlax-get-property (list entity property)))
  (if (not (equal old target))
    (lwd:write entity 'vlax-put-property (list entity property target)))
)

(defun lwd:color-property (entity property)
  (if (lwd:color-differs (lwd:value 'vlax-get-property (list entity property)))
    (lwd:write entity 'vlax-put-property (list entity property lwd-color-object)))
)

(defun lwd:restore-table (/ table)
  (if lwd-suppressed-table
    (progn
      (setq table lwd-suppressed-table lwd-suppressed-table nil)
      (if (vl-catch-all-error-p
            (vl-catch-all-apply 'vla-put-RegenerateTableSuppressed (list table :vlax-false)))
        (setq lwd-restore-issues (1+ lwd-restore-issues)))))
)

(defun lwd:table-write (table method arguments)
  (if lwd-table-suppress
    (progn
      (setq lwd-table-suppress nil lwd-suppressed-table table)
      (lwd:write table 'vla-put-RegenerateTableSuppressed (list table :vlax-true))))
  (lwd:write table method arguments)
)

(defun lwd:table-cell (table row column / edge args weight-mask color-mask changed)
  (setq weight-mask 0 color-mask 0)
  (foreach edge '(1 2 4 8)
    (setq args (list table row column edge))
    (if (and lwd-weight
             (not (equal lwd-weight (lwd:value 'vla-GetCellGridLineWeight args))))
      (setq weight-mask (logior weight-mask edge)))
    (if (and lwd-color-object
             (lwd:color-differs (lwd:value 'vla-GetCellGridColor args)))
      (setq color-mask (logior color-mask edge))))
  (if (> weight-mask 0)
    (setq changed
      (lwd:table-write table 'vla-SetCellGridLineWeight
        (list table row column weight-mask lwd-weight))))
  (if (> color-mask 0)
    (setq changed
      (or (lwd:table-write table 'vla-SetCellGridColor
            (list table row column color-mask lwd-color-object))
          changed)))
  (if (and lwd-color-object
           (lwd:color-differs (lwd:value 'vla-GetCellContentColor (list table row column))))
    (setq changed
      (or (lwd:table-write table 'vla-SetCellContentColor
            (list table row column lwd-color-object))
          changed)))
  changed
)

(defun lwd:table-properties (table / rows columns row column lwd-table-suppress changed)
  (setq rows (lwd:value 'vla-get-Rows (list table))
        columns (lwd:value 'vla-get-Columns (list table)))
  (if (and (numberp rows) (numberp columns))
    (progn
      (setq row 0
            lwd-table-suppress
              (equal :vlax-false (lwd:value 'vla-get-RegenerateTableSuppressed (list table))))
      (repeat rows
        (setq column 0)
        (repeat columns
          (setq changed (or (lwd:table-cell table row column) changed)
                column (1+ column)))
        (setq row (1+ row)))
      (lwd:restore-table))
    (setq lwd-issues (1+ lwd-issues)))
  changed
)

;; Remove only MTEXT color escapes. Leave literal backslashes and other formatting.
(defun lwd:strip-text-colors (text / start scan slash control last-digit digits pieces)
  (setq start 0 scan 0)
  (while (and (< scan (strlen text)) (setq slash (vl-string-position 92 text scan)))
    (setq control (substr text (+ slash 2) 1) scan (+ slash 2))
    (if (and (< scan (strlen text))
             (member control '("C" "c"))
             (setq last-digit (vl-string-position 59 text scan))
             (<= 1 (- last-digit scan) 10)
             (setq digits (substr text (1+ scan) (- last-digit scan)))
             (not (wcmatch digits "*[~0-9]*")))
      (progn
        (if (> slash start)
          (setq pieces (cons (substr text (1+ start) (- slash start)) pieces)))
        (setq start (1+ last-digit) scan start))))
  (if (<= (1+ start) (strlen text))
    (setq pieces (cons (substr text (1+ start)) pieces)))
  (if pieces (apply 'strcat (reverse pieces)) "")
)

(defun lwd:field-text-p (entity text / dictionary)
  (or (vl-string-search "%<" text)
      (and (lwd:true-p (lwd:value 'vla-get-HasExtensionDictionary (list entity)))
           (setq dictionary (lwd:value 'vla-GetExtensionDictionary (list entity)))
           (lwd:value 'vla-Item (list dictionary "ACAD_FIELD"))))
)

(defun lwd:color-text-property (entity property prefix / old new)
  (setq old (lwd:value 'vlax-get-property (list entity property)))
  (cond
    ((not (eq (type old) 'STR)) (setq lwd-issues (1+ lwd-issues)) nil)
    ((= old "") nil)
    ((= old (setq new (strcat prefix (lwd:strip-text-colors old)))) nil)
    ((or (lwd:field-text-p entity old)
         (and (member property '(TextString TextOverride))
              (or (>= (strlen old) 256) (> (strlen new) 256))))
     (setq lwd-text-skipped (1+ lwd-text-skipped)) nil)
    ((lwd:write entity 'vlax-put-property (list entity property new))
     (if (eq property 'MTextAttributeContent)
       (lwd:write entity 'vla-UpdateMTextAttribute (list entity)))
     T)
  )
)

;; MTEXT can be longer than the ActiveX TextString limit. Keep its DXF chunks.
(defun lwd:mtext (entity / ename data item text-parts in-mtext old new updated)
  (if (and (setq ename (lwd:value 'vlax-vla-object->ename (list entity)))
           (setq data (entget ename)))
    (progn
      (foreach item data
        (if (= (car item) 100) (setq in-mtext (= (cdr item) "AcDbMText")))
        (if (and in-mtext (member (car item) '(1 3)))
          (setq text-parts (cons (cdr item) text-parts))))
      (if (and text-parts
               (setq old (apply 'strcat (reverse text-parts)))
               (not (equal old (setq new (lwd:strip-text-colors old)))))
        (if (lwd:field-text-p entity old)
          (progn (setq lwd-text-skipped (1+ lwd-text-skipped)) nil)
          (progn
            (setq in-mtext nil)
            (foreach item data
              (if (= (car item) 100) (setq in-mtext (= (cdr item) "AcDbMText")))
              (cond
                ((and in-mtext (= (car item) 3)) nil)
                ((and in-mtext (= (car item) 1))
                 (while (> (strlen new) 250)
                   (setq updated (cons (cons 3 (substr new 1 250)) updated)
                         new (substr new 251)))
                 (setq updated (cons (cons 1 new) updated)))
                (T (setq updated (cons item updated)))))
            (lwd:write entity 'entmod (list (reverse updated)))))))
    (progn (setq lwd-issues (1+ lwd-issues)) nil))
)

(defun lwd:dimension-components (entity / property changed dimension-color)
  (if lwd-weight
    (foreach property '(DimensionLineWeight ExtensionLineWeight)
      (if (vlax-property-available-p entity property T)
        (setq changed (or (lwd:number-property entity property lwd-weight) changed)))))
  (if lwd-color-object
    (progn
      ;; DIMCLRD/E/T are indexed. ByBlock inherits the owning dimension's RGB.
      (setq dimension-color (if lwd-color-rgb 0 lwd-color-index))
      (foreach property '(DimensionLineColor ExtensionLineColor TextColor)
        (if (vlax-property-available-p entity property T)
          (setq changed (or (lwd:number-property entity property dimension-color) changed))))
      (if (vlax-property-available-p entity 'TextOverride T)
        (setq changed (or (lwd:color-text-property entity 'TextOverride "") changed)))))
  changed
)

(defun lwd:leader-components (entity / changed content name)
  (if lwd-weight
    (setq changed (lwd:number-property entity 'LeaderLineWeight lwd-weight)))
  (if lwd-color-object
    (setq changed (or (lwd:color-property entity 'LeaderLineColor) changed)))
  (setq content (lwd:value 'vla-get-ContentType (list entity)))
  (cond
    ((and lwd-color-object (equal content acMTextContent))
     (setq changed
       (or (lwd:color-text-property entity 'TextString lwd-text-prefix) changed)))
    ((equal content acBlockContent)
     (if (setq name (lwd:value 'vla-get-ContentBlockName (list entity)))
       (lwd:enqueue name)))
  )
  changed
)

(defun lwd:edit-entity (entity kind / changed)
  (setq lwd-processed (1+ lwd-processed))
  (if lwd-weight
    (setq changed (lwd:number-property entity 'Lineweight lwd-weight)))
  (if lwd-color-object
    (setq changed (or (lwd:color-property entity 'TrueColor) changed)))
  (cond
    ((wcmatch kind "ACDB*DIMENSION*,ACDBLEADER,ACDBFCF,ACDBTOLERANCE")
     (setq changed (or (lwd:dimension-components entity) changed)))
    ((= kind "ACDBMLEADER")
     (setq changed (or (lwd:leader-components entity) changed)))
    ((= kind "ACDBTABLE")
     (setq changed (or (lwd:table-properties entity) changed)))
    ((and lwd-color-object (= kind "ACDBMTEXT"))
     (setq changed (or (lwd:mtext entity) changed)))
    ((and lwd-color-object
          (member kind '("ACDBATTRIBUTE" "ACDBATTRIBUTEREFERENCE" "ACDBATTRIBUTEDEFINITION"))
          (lwd:true-p (lwd:value 'vla-get-MTextAttribute (list entity))))
     (setq changed (or (lwd:color-text-property entity 'MTextAttributeContent "") changed)))
  )
  (if changed (setq lwd-changed (1+ lwd-changed)))
  (if (= 0 (rem lwd-processed 50000))
    (prompt (strcat (lwd:ru "\nProsmotreno ob~ektov ") (itoa lwd-processed))))
)

(defun lwd:enqueue (name / key)
  (if (and name (/= name ""))
    (progn
      (setq key (strcase name))
      (if lwd-dictionary
        (if (not (lwd:true-p (vlax-invoke-method lwd-dictionary 'Exists key)))
          (progn
            (vlax-invoke-method lwd-dictionary 'Add key 1)
            (setq lwd-pending (cons name lwd-pending))))
        (if (not (member key lwd-seen))
          (setq lwd-seen (cons key lwd-seen)
                lwd-pending (cons name lwd-pending))))))
)

(defun lwd:edit-insert (entity / name effective attributes attribute)
  ;; Visit the evaluated definition and the source of a dynamic insertion.
  (if (lwd:true-p (lwd:value 'vla-get-IsDynamicBlock (list entity)))
    (if (setq effective (lwd:value 'vla-get-EffectiveName (list entity)))
      (lwd:enqueue effective)
      (setq lwd-issues (1+ lwd-issues))))
  (if (setq name (lwd:value 'vla-get-Name (list entity)))
    (lwd:enqueue name)
    (setq lwd-issues (1+ lwd-issues)))
  (if (lwd:true-p (lwd:value 'vla-get-HasAttributes (list entity)))
    (progn
      (setq attributes (lwd:call 'vlax-invoke (list entity 'GetAttributes)))
      (if (listp attributes)
        (foreach attribute attributes (lwd:visit-entity attribute))
        (setq lwd-issues (1+ lwd-issues)))))
)

(defun lwd:visit-entity (entity / kind)
  (setq kind (lwd:value 'vla-get-ObjectName (list entity))
        kind (if kind (strcase kind) ""))
  (lwd:edit-entity entity kind)
  (if (member kind '("ACDBBLOCKREFERENCE" "ACDBMINSERTBLOCK" "ACDBEXTERNALREFERENCE"))
    (lwd:edit-insert entity))
)

(defun lwd:visit-block (name / flags block entity)
  (setq flags (cdr (assoc 70 (tblsearch "BLOCK" name))))
  (cond
    ((and flags (/= 0 (logand flags 28)))
     (setq lwd-xrefs (1+ lwd-xrefs)))
    ((setq block (lwd:value 'vla-Item (list lwd-blocks name)))
     (if (lwd:true-p (lwd:value 'vla-get-IsXRef (list block)))
       (setq lwd-xrefs (1+ lwd-xrefs))
       (progn
         (setq lwd-definitions (1+ lwd-definitions))
         (vlax-for entity block (lwd:visit-entity entity)))))
    (T (setq lwd-issues (1+ lwd-issues)))
  )
)

(defun lwd:cleanup (/ layer object)
  (lwd:restore-table)
  (foreach layer lwd-unlocked
    (if (and (not (lwd:true-p (vl-catch-all-apply 'vla-get-Lock (list layer))))
             (vl-catch-all-error-p (vl-catch-all-apply 'vla-put-Lock (list layer :vlax-true))))
      (setq lwd-restore-issues (1+ lwd-restore-issues))))
  (setq lwd-unlocked nil)
  (if lwd-undo
    (progn
      (setq lwd-undo nil)
      (if (vl-catch-all-error-p (vl-catch-all-apply 'vla-EndUndoMark (list lwd-doc)))
        (setq lwd-restore-issues (1+ lwd-restore-issues)))))
  (foreach object (list lwd-color-object lwd-dictionary)
    (if object (vl-catch-all-apply 'vlax-release-object (list object))))
  (setq lwd-color-object nil lwd-dictionary nil)
  (if (> lwd-restore-issues 0)
    (prompt (lwd:ru "\nProver' blokirovku sloyov, obnovlenie tablic i gruppu otmeny.")))
)

(defun lwd:report ()
  (prompt
    (strcat (lwd:ru "\nIzmeneno ob~ektov ") (itoa lwd-changed)
            (lwd:ru " iz ") (itoa lwd-processed)
            (lwd:ru ". Opredelenij blokov obrabotano ") (itoa lwd-definitions) "."))
  (if (> lwd-issues 0)
    (prompt (strcat (lwd:ru "\nNedostupnyx ob~ektov ili svojstv ") (itoa lwd-issues) ".")))
  (if (> lwd-xrefs 0)
    (prompt (strcat (lwd:ru "\nVneshnix ssylok obrabotano tol'ko na urovne vstavki ")
                    (itoa lwd-xrefs) ".")))
  (if (> lwd-text-skipped 0)
    (prompt (strcat (lwd:ru "\nPropushcheno pereopredelenij cveta teksta (polya ili dlinnyj tekst) ")
                    (itoa lwd-text-skipped) ".")))
)

(defun lwd:text-prefix ()
  (if lwd-color-rgb
    (strcat "\\c"
      (itoa (+ (car lwd-color-rgb) (* 256 (cadr lwd-color-rgb)) (* 65536 (caddr lwd-color-rgb))))
      ";")
    (strcat "\\C" (itoa lwd-color-index) ";"))
)

(defun c:LWDEEP (/ *error* selection mode spec acad index entity name
                  lwd-doc lwd-blocks lwd-layers lwd-weight lwd-unlocked
                  lwd-color-object lwd-color-method lwd-color-index lwd-color-rgb
                  lwd-color-name lwd-color-book lwd-text-prefix
                  lwd-suppressed-table lwd-undo lwd-dictionary lwd-seen lwd-pending
                  lwd-processed lwd-changed lwd-definitions lwd-issues lwd-xrefs
                  lwd-restore-issues lwd-text-skipped)
  (setq lwd-processed 0 lwd-changed 0 lwd-definitions 0 lwd-issues 0
        lwd-xrefs 0 lwd-restore-issues 0 lwd-text-skipped 0)
  (defun *error* (message)
    (setq selection nil)
    (lwd:cleanup)
    (if (> lwd-changed 0)
      (vl-catch-all-apply 'vla-Regen (list lwd-doc 1)))
    (if (lwd:cancelled-p message)
      (prompt (lwd:ru "\n|LWDEEP| prervan."))
      (if message (prompt (strcat (lwd:ru "\nOshibka |LWDEEP|. ") message))))
    (if (> lwd-processed 0) (lwd:report))
    (princ))

  (setq selection (ssget "_I"))
  (if (null selection)
    (progn
      (prompt (lwd:ru "\nVyberi ob~ekty i bloki, zatem nazhmi |Enter|."))
      (setq selection (ssget))))
  (cond
    ((null selection)
     (prompt (lwd:ru "\nOb~ekty ne vybrany.")))
    (T
     (prompt (lwd:ru "\nObrabotka bloka obnovit ego soderzhimoe vo vsex vstavkax."))
     (setq mode (lwd:ask-mode))
     (cond
       ((and (/= mode 2) (null (setq spec (lwd:ask-color))))
        (prompt (lwd:ru "\nVybor cveta otmenyon.")))
       (T
        (if (/= mode 1) (setq lwd-weight (lwd:ask-weight)))
        (setq acad (vlax-get-acad-object)
              lwd-doc (vla-get-ActiveDocument acad)
              lwd-blocks (vla-get-Blocks lwd-doc)
              lwd-layers (vla-get-Layers lwd-doc))
        (if (and spec (not (lwd:make-color acad spec)))
          (progn
            (lwd:cleanup)
            (prompt (lwd:ru "\nNe udalos' podgotovit' cvet. Obrabotka otmenena.")))
          (progn
            (if spec (setq lwd-text-prefix (lwd:text-prefix)))
            (setq lwd-dictionary (lwd:value 'vlax-create-object (list "Scripting.Dictionary")))
            (if (= 1 (logand (getvar "UNDOCTL") 9))
              (setq lwd-undo
                (not (vl-catch-all-error-p (lwd:call 'vla-StartUndoMark (list lwd-doc))))))
            ;; Selection sets with more than 32767 entries need a real index.
            (setq index 0.0)
            (repeat (sslength selection)
              (setq entity (lwd:value 'vlax-ename->vla-object (list (ssname selection index))))
              (if entity (lwd:visit-entity entity) (setq lwd-issues (1+ lwd-issues)))
              (setq index (+ index 1.0)))
            (setq selection nil)
            (while lwd-pending
              (setq name (car lwd-pending) lwd-pending (cdr lwd-pending))
              (lwd:visit-block name))
            (lwd:cleanup)
            (if (> lwd-changed 0)
              (vl-catch-all-apply 'vla-Regen (list lwd-doc 1)))
            (lwd:report)))
       )
     ))
  )
  (princ)
)

(princ (lwd:ru "\n|LWDEEP 2.0| zagruzhen. Komanda |LWDEEP|."))
(princ)
