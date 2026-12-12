;;; RANDZ 1.2 | Commands: RZ, RANDZ | 2026-11-25
;;; Windows AutoCAD / Civil 3D. One drawing unit = one metre.
;;; Existing POINT entities and editable Civil 3D COGO points are supported.
;;; Z values are drawn independently from the inclusive 0.001 m grid.
;;; The TEXT value is round((new Z - design Z) * 1000), signed millimetres.
;;; TEXT insertion Z equals point Z. XY offsets / rotation use world XY.
;;; Labels are ordinary editable TEXT, not persistent reactors or fields.
;;; Running RZ again creates new labels; delete unwanted old labels first.
;;; Use APPLOAD, select this file, then type RZ.
;;; Settings are remembered in this drawing session only.
;;; No system variables, text styles or existing layer properties are changed.
;;; The distributed source is ASCII; Russian UI is decoded at runtime.

(vl-load-com)

(setq *rz:unicode*
  (vl-catch-all-apply 'getvar '("LISPSYS")))
(setq *rz:unicode*
  (and (not (vl-catch-all-error-p *rz:unicode*))
       (numberp *rz:unicode*)
       (> *rz:unicode* 0)))

(defun RZ:ru (codes)
  (vl-list->string
    (if *rz:unicode*
      codes
      (mapcar
        '(lambda (code)
          (cond
            ((and (>= code 1040) (<= code 1103)) (- code 848))
            ((= code 1025) 168)
            ((= code 1105) 184)
            (T code)))
        codes))))

(defun RZ:get (key cfg) (cdr (assoc key cfg)))

;;; Decimal input: comma or dot, no silently accepted trailing garbage.
(defun RZ:parse-real (s / codes pos code dots digits good)
  (setq s (vl-string-translate "," "." (vl-string-trim " \t\r\n" s))
        codes (vl-string->list s)
        pos 0 dots 0 digits 0 good T)
  (foreach code codes
    (cond
      ((and (= pos 0) (member code '(43 45))))
      ((and (>= code 48) (<= code 57)) (setq digits (1+ digits)))
      ((= code 46) (setq dots (1+ dots)))
      (T (setq good nil)))
    (setq pos (1+ pos)))
  (if (and good (> digits 0) (<= dots 1)) (atof s)))

;;; Half-away-from-zero, with sub-nanometre floating-point tolerance.
(defun RZ:round (value)
  (if (< value 0.0)
    (- (fix (+ (- value) 0.500001)))
    (fix (+ value 0.500001))))

(defun RZ:snap-int (value / near)
  (setq near (RZ:round value))
  (if (<= (abs (- value near)) 0.000001) (float near) value))

(defun RZ:floor (value / whole)
  (setq value (RZ:snap-int value) whole (fix value))
  (if (< value whole) (1- whole) whole))

(defun RZ:ceil (value / whole)
  (setq value (RZ:snap-int value) whole (fix value))
  (if (> value whole) (1+ whole) whole))

(defun RZ:deviation (newz design / mm)
  (setq mm (RZ:round (* 1000.0 (- newz design))))
  (strcat (if (> mm 0) "+" "") (itoa mm)))

;;; Park-Miller 48271, real arithmetic to avoid 32-bit overflow.
;;; The seed is initialised once, never per point.
(defun RZ:seed (/ stamp)
  (if (not (and (numberp *rz:seed*)
                (>= *rz:seed* 1.0) (< *rz:seed* 2147483647.0)))
    (progn
      (setq stamp (+ (abs (float (getvar "MILLISECS")))
                     (* 86400000.0 (rem (getvar "DATE") 1.0))))
      (setq *rz:seed* (+ 1.0 (fix (rem stamp 2147483646.0)))))))

(defun RZ:rand-word ()
  (setq *rz:seed* (rem (* 48271.0 *rz:seed*) 2147483647.0))
  (- *rz:seed* 1.0))

;;; Rejection sampling avoids modulo bias. count <= 2,000,000,001.
(defun RZ:rand-index (count / limit value)
  (setq limit (* (fix (/ 2147483646.0 count)) (float count))
        value (RZ:rand-word))
  (while (>= value limit) (setq value (RZ:rand-word)))
  (fix (rem value (float count))))

(defun RZ:rand-mm (low high)
  (+ low (RZ:rand-index (1+ (- high low)))))

(defun RZ:styles (/ rec names)
  (setq rec (tblnext "STYLE" T))
  (while rec
    (if (= 0 (logand 17 (cdr (assoc 70 rec))))
      (setq names (cons (cdr (assoc 2 rec)) names)))
    (setq rec (tblnext "STYLE")))
  (acad_strlsort names))

(defun RZ:layer-writable (name / rec flags)
  (and
    (setq rec (tblsearch "LAYER" name))
    (setq flags (cdr (assoc 70 rec)))
    (= 0 (logand 21 flags))
    (> (cdr (assoc 62 rec)) 0)))

(defun RZ:entity-writable (ename / data layer obj)
  (and
    (setq data (entget ename))
    (setq layer (tblsearch "LAYER" (cdr (assoc 8 data))))
    (= 0 (logand 20 (cdr (assoc 70 layer))))
    (setq obj (vlax-ename->vla-object ename))
    (vlax-write-enabled-p obj)))

(defun RZ:defaults (styles / cfg sty)
  (setq cfg
    (if *rz:settings*
      *rz:settings*
      (list (cons 'zmin 3.696) (cons 'zmax 3.709)
            (cons 'design 3.700) (cons 'height 0.10)
            (cons 'dx 0.15) (cons 'dy 0.15) (cons 'deg 0.0)
            (cons 'style (getvar "TEXTSTYLE"))
            (cons 'layer "RZ_OTKL"))))
  (if (not (member (RZ:get 'style cfg) styles))
    (progn
      (setq sty (if (member (getvar "TEXTSTYLE") styles)
                  (getvar "TEXTSTYLE") (car styles)))
      (setq cfg (subst (cons 'style sty) (assoc 'style cfg) cfg))))
  cfg)

;;; Return (tile-key . message), or nil when all values are valid.
(defun RZ:validate (cfg / key bad val lo hi layer)
  (foreach key '(zmin zmax design height dx dy deg)
    (if (and (not bad) (not (numberp (RZ:get key cfg))))
      (setq bad (cons (vl-symbol-name key)
        (RZ:ru '(1042 1074 1077 1076 1080 32 1095 1080 1089 1083 1086 46 32 1056 1072 1079 1076 1077 1083 1080 1090 1077 1083 1100 58 32 1090 1086 1095 1082 1072 32 1080 1083 1080 32 1079 1072 1087 1103 1090 1072 1103))))))
  (if (not bad)
    (foreach key '(zmin zmax design dx dy deg)
      (if (and (not bad) (> (abs (RZ:get key cfg)) 1000000.0))
        (setq bad (cons (vl-symbol-name key)
          (RZ:ru '(1044 1086 1087 1091 1089 1090 1080 1084 1086 1077 32 1072 1073 1089 1086 1083 1102 1090 1085 1086 1077 32 1079 1085 1072 1095 1077 1085 1080 1077 58 32 1085 1077 32 1073 1086 1083 1077 1077 32 49 48 48 48 48 48 48)))))))
  (if (not bad)
    (progn
      (setq lo (RZ:get 'zmin cfg) hi (RZ:get 'zmax cfg)
            layer (RZ:get 'layer cfg))
      (cond
        ((> lo hi)
          (setq bad (cons "ZMIN" (RZ:ru '(1053 1080 1078 1085 1103 1103 32 1075 1088 1072 1085 1080 1094 1072 32 1076 1086 1083 1078 1085 1072 32 1073 1099 1090 1100 32 1085 1077 32 1074 1099 1096 1077 32 1074 1077 1088 1093 1085 1077 1081)))))
        ((> (RZ:ceil (* lo 1000.0)) (RZ:floor (* hi 1000.0)))
          (setq bad (cons "ZMIN" (RZ:ru '(1042 32 1076 1080 1072 1087 1072 1079 1086 1085 1077 32 1085 1077 1090 32 1086 1090 1084 1077 1090 1086 1082 32 1089 32 1096 1072 1075 1086 1084 32 48 46 48 48 49 32 1084)))))
        ((or (<= (RZ:get 'height cfg) 0.0)
             (> (RZ:get 'height cfg) 1000000.0))
          (setq bad (cons "HEIGHT" (RZ:ru '(1042 1099 1089 1086 1090 1072 32 1090 1077 1082 1089 1090 1072 32 1076 1086 1083 1078 1085 1072 32 1073 1099 1090 1100 32 1073 1086 1083 1100 1096 1077 32 48 32 1080 32 1085 1077 32 1073 1086 1083 1100 1096 1077 32 49 48 48 48 48 48 48)))))
        ((or (= layer "") (not (snvalid layer)) (wcmatch layer "*|*"))
          (setq bad (cons "LAYER" (RZ:ru '(1053 1077 1076 1086 1087 1091 1089 1090 1080 1084 1086 1077 32 1080 1084 1103 32 1089 1083 1086 1103)))))
        ((and (tblsearch "LAYER" layer) (not (RZ:layer-writable layer)))
          (setq bad (cons "LAYER" (RZ:ru '(1057 1083 1086 1081 32 1090 1077 1082 1089 1090 1072 32 1074 1099 1082 1083 1102 1095 1077 1085 44 32 1079 1072 1084 1086 1088 1086 1078 1077 1085 44 32 1079 1072 1073 1083 1086 1082 1080 1088 1086 1074 1072 1085 32 1080 1083 1080 32 1074 1085 1077 1096 1085 1080 1081))))))))
  bad)

(defun RZ:dcl-lines ()
  (list
    "rz_dialog : dialog { label = \"RANDZ | Z + TEXT\";"
    "  : text { key = \"INTRO\"; width = 67; }"
    "  : boxed_column { label = \"Z\";"
    "    : row { : text { key = \"L_ZMIN\"; width = 31; } : edit_box { key = \"ZMIN\"; edit_width = 20; } }"
    "    : row { : text { key = \"L_ZMAX\"; width = 31; } : edit_box { key = \"ZMAX\"; edit_width = 20; } }"
    "    : row { : text { key = \"L_DESIGN\"; width = 31; } : edit_box { key = \"DESIGN\"; edit_width = 20; } }"
    "    : text { key = \"GRID\"; width = 67; }"
    "  }"
    "  : boxed_column { label = \"TEXT\";"
    "    : row { : text { key = \"L_STYLE\"; width = 31; } : popup_list { key = \"STYLE\"; width = 27; } }"
    "    : row { : text { key = \"L_HEIGHT\"; width = 31; } : edit_box { key = \"HEIGHT\"; edit_width = 20; } }"
    "    : row { : text { key = \"L_DX\"; width = 31; } : edit_box { key = \"DX\"; edit_width = 20; } }"
    "    : row { : text { key = \"L_DY\"; width = 31; } : edit_box { key = \"DY\"; edit_width = 20; } }"
    "    : row { : text { key = \"L_DEG\"; width = 31; } : edit_box { key = \"DEG\"; edit_width = 20; } }"
    "    : row { : text { key = \"L_LAYER\"; width = 31; } : edit_box { key = \"LAYER\"; edit_width = 20; } }"
    "    : text { key = \"SAMEZ\"; width = 67; }"
    "    : text { key = \"AXES\"; width = 67; }"
    "  }"
    "  : text { key = \"REPEAT\"; width = 67; }"
    "  : text { key = \"ERROR\"; width = 67; }"
    "  spacer; ok_cancel;"
    "}"))

(defun RZ:accept (/ cfg key bad)
  (setq cfg nil)
  (foreach key '(zmin zmax design height dx dy deg)
    (setq cfg (cons
      (cons key (RZ:parse-real (get_tile (vl-symbol-name key)))) cfg)))
  (setq cfg (append cfg
    (list (cons 'style (nth (atoi (get_tile "STYLE")) rz:style-list))
          (cons 'layer (vl-string-trim " \t" (get_tile "LAYER"))))))
  (if (setq bad (RZ:validate cfg))
    (progn (set_tile "ERROR" (cdr bad)) (mode_tile (car bad) 2))
    (progn (setq rz:dialog-result cfg) (done_dialog 1))))

(defun RZ:dialog (cfg / rz:style-list rz:dialog-result row key code)
  (setq rz:style-list (RZ:styles))
  (if (not rz:style-list)
    (alert (RZ:ru '(1042 32 1095 1077 1088 1090 1077 1078 1077 32 1085 1077 1090 32 1076 1086 1089 1090 1091 1087 1085 1099 1093 32 1090 1077 1082 1089 1090 1086 1074 1099 1093 32 1089 1090 1080 1083 1077 1081)))
    (progn
      (setq cfg (RZ:defaults rz:style-list)
            rz:dcl-path (vl-filename-mktemp "RANDZ_" nil ".dcl")
            rz:dcl-file (open rz:dcl-path "w"))
      (if rz:dcl-file
        (progn
          (foreach row (RZ:dcl-lines) (write-line row rz:dcl-file))
          (close rz:dcl-file)
          (setq rz:dcl-file nil rz:dcl-id (load_dialog rz:dcl-path))
          (if (and (>= rz:dcl-id 0) (new_dialog "rz_dialog" rz:dcl-id))
            (progn
              (foreach row
                (list
                  (cons "INTRO" (RZ:ru '(1054 1090 1084 1077 1090 1082 1080 32 1074 32 1084 1077 1090 1088 1072 1093 46 32 1054 1090 1082 1083 1086 1085 1077 1085 1080 1103 32 1086 1090 32 1087 1088 1086 1077 1082 1090 1072 32 1074 32 1084 1080 1083 1083 1080 1084 1077 1090 1088 1072 1093)))
                  (cons "L_ZMIN" (RZ:ru '(1053 1080 1078 1085 1103 1103 32 1075 1088 1072 1085 1080 1094 1072 32 90 44 32 1084)))
                  (cons "L_ZMAX" (RZ:ru '(1042 1077 1088 1093 1085 1103 1103 32 1075 1088 1072 1085 1080 1094 1072 32 90 44 32 1084)))
                  (cons "L_DESIGN" (RZ:ru '(1055 1088 1086 1077 1082 1090 1085 1072 1103 32 1086 1090 1084 1077 1090 1082 1072 44 32 1084)))
                  (cons "GRID" (RZ:ru '(1064 1072 1075 32 90 58 32 48 46 48 48 49 32 1084 46 32 1054 1073 1077 32 1075 1088 1072 1085 1080 1094 1099 32 1074 1082 1083 1102 1095 1077 1085 1099 46 32 1055 1086 1074 1090 1086 1088 1099 32 1074 1086 1079 1084 1086 1078 1085 1099)))
                  (cons "L_STYLE" (RZ:ru '(1057 1090 1080 1083 1100 32 1090 1077 1082 1089 1090 1072)))
                  (cons "L_HEIGHT" (RZ:ru '(1042 1099 1089 1086 1090 1072 32 1090 1077 1082 1089 1090 1072 44 32 1077 1076 46 32 1095 1077 1088 1090 1077 1078 1072)))
                  (cons "L_DX" (RZ:ru '(1054 1090 1089 1090 1091 1087 32 1087 1086 32 88 44 32 1077 1076 46 32 1095 1077 1088 1090 1077 1078 1072)))
                  (cons "L_DY" (RZ:ru '(1054 1090 1089 1090 1091 1087 32 1087 1086 32 89 44 32 1077 1076 46 32 1095 1077 1088 1090 1077 1078 1072)))
                  (cons "L_DEG" (RZ:ru '(1055 1086 1074 1086 1088 1086 1090 44 32 1075 1088 1072 1076 1091 1089 1099)))
                  (cons "L_LAYER" (RZ:ru '(1057 1083 1086 1081 32 1090 1077 1082 1089 1090 1072 32 40 1084 1086 1078 1085 1086 32 1085 1086 1074 1099 1081 41)))
                  (cons "SAMEZ" (RZ:ru '(90 32 1074 1089 1090 1072 1074 1082 1080 32 1090 1077 1082 1089 1090 1072 32 1088 1072 1074 1085 1072 32 1085 1086 1074 1086 1081 32 90 32 1090 1086 1095 1082 1080 46 32 1058 1077 1082 1089 1090 58 32 43 57 32 47 32 45 51 32 47 32 48)))
                  (cons "AXES" (RZ:ru '(1054 1090 1089 1090 1091 1087 1099 32 1080 32 1087 1086 1074 1086 1088 1086 1090 32 1086 1090 1085 1086 1089 1080 1090 1077 1083 1100 1085 1086 32 1084 1080 1088 1086 1074 1086 1081 32 88 89 46 32 49 32 1077 1076 46 32 61 32 49 32 1084)))
                  (cons "REPEAT" (RZ:ru '(1050 1072 1078 1076 1099 1081 32 1079 1072 1087 1091 1089 1082 32 1089 1086 1079 1076 1072 1105 1090 32 1085 1086 1074 1099 1077 32 1087 1086 1076 1087 1080 1089 1080 46 32 1040 1074 1090 1086 1089 1074 1103 1079 1080 32 1085 1077 1090))))
                (set_tile (car row) (cdr row)))
              (foreach key '(zmin zmax design height dx dy deg)
                (set_tile (vl-symbol-name key) (rtos (RZ:get key cfg) 2 6)))
              (set_tile "LAYER" (RZ:get 'layer cfg))
              (start_list "STYLE")
              (mapcar 'add_list rz:style-list)
              (end_list)
              (set_tile "STYLE" (itoa (vl-position (RZ:get 'style cfg) rz:style-list)))
              (action_tile "accept" "(RZ:accept)")
              (action_tile "cancel" "(done_dialog 0)")
              (mode_tile "ZMIN" 2)
              (setq code (start_dialog))
              (if (/= code 1) (setq rz:dialog-result nil)))
            (alert (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1086 1090 1082 1088 1099 1090 1100 32 1086 1082 1085 1086 32 1085 1072 1089 1090 1088 1086 1077 1082 32 82 65 78 68 90)))))
        (alert (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1089 1086 1079 1076 1072 1090 1100 32 1074 1088 1077 1084 1077 1085 1085 1099 1081 32 1092 1072 1081 1083 32 1086 1082 1085 1072 32 1085 1072 1089 1090 1088 1086 1077 1082))))))
  (RZ:close-dialog)
  rz:dialog-result)

(defun RZ:close-dialog ()
  (if rz:dcl-file
    (progn (vl-catch-all-apply 'close (list rz:dcl-file))
           (setq rz:dcl-file nil)))
  (if (and rz:dcl-id (>= rz:dcl-id 0))
    (vl-catch-all-apply 'unload_dialog (list rz:dcl-id)))
  (setq rz:dcl-id nil)
  (if rz:dcl-path (vl-catch-all-apply 'vl-file-delete (list rz:dcl-path)))
  (setq rz:dcl-path nil))

(defun RZ:ensure-layer (name)
  (if (tblsearch "LAYER" name)
    (RZ:layer-writable name)
    (if (entmake
          (list '(0 . "LAYER") '(100 . "AcDbSymbolTableRecord")
                '(100 . "AcDbLayerTableRecord") (cons 2 name)
                '(70 . 0) '(62 . 7) '(6 . "Continuous"))) T)))

(defun RZ:point-xyz (ename / data obj)
  (setq data (entget ename))
  (cond
    ((= (cdr (assoc 0 data)) "POINT") (cdr (assoc 10 data)))
    ((= (cdr (assoc 0 data)) "AECC_COGO_POINT")
      (setq obj (vlax-ename->vla-object ename))
      (list (vlax-get-property obj 'Easting)
            (vlax-get-property obj 'Northing)
            (vlax-get-property obj 'Elevation)))))

(defun RZ:set-z (ename newz / data xyz obj)
  (setq data (entget ename))
  (cond
    ((= (cdr (assoc 0 data)) "POINT")
      (setq xyz (cdr (assoc 10 data)))
      (if (entmod (subst (cons 10 (list (car xyz) (cadr xyz) newz))
                        (assoc 10 data) data))
        (progn (entupd ename) T)))
    ((= (cdr (assoc 0 data)) "AECC_COGO_POINT")
      (setq obj (vlax-ename->vla-object ename))
      (if (vlax-property-available-p obj 'Elevation T)
        (progn (vlax-put-property obj 'Elevation newz) T)))))

(defun RZ:text-data (xyz value cfg / sty width oblique flags theta ins)
  (setq sty (tblsearch "STYLE" (RZ:get 'style cfg))
        width (cdr (assoc 41 sty))
        oblique (cdr (assoc 50 sty))
        flags (cdr (assoc 71 sty))
        theta (* pi (/ (rem (RZ:get 'deg cfg) 360.0) 180.0))
        ins (list (+ (car xyz) (RZ:get 'dx cfg))
                  (+ (cadr xyz) (RZ:get 'dy cfg))
                  (caddr xyz)))
  (if (or (not width) (<= width 0)) (setq width 1.0))
  (if (not oblique) (setq oblique 0.0))
  (if (not flags) (setq flags 0))
  (list '(0 . "TEXT") '(100 . "AcDbEntity")
        (cons 8 (RZ:get 'layer cfg)) '(62 . 256) '(6 . "ByLayer")
        '(370 . -1) '(100 . "AcDbText")
        (cons 10 ins) (cons 40 (RZ:get 'height cfg)) (cons 1 value)
        (cons 50 theta) (cons 41 width) (cons 51 oblique)
        (cons 7 (RZ:get 'style cfg)) (cons 71 flags)
        '(72 . 0) (cons 11 ins) '(210 0.0 0.0 1.0)
        '(100 . "AcDbText") '(73 . 0)))

(defun RZ:make-text (xyz value cfg)
  (if (entmake (RZ:text-data xyz value cfg)) (entlast)))

(defun RZ:apply-one (ename cfg / xyz newz actual obj)
  (cond
    ((not (RZ:entity-writable ename))
      (list nil (RZ:ru '(1058 1086 1095 1082 1072 32 1080 1083 1080 32 1077 1105 32 1089 1083 1086 1081 32 1079 1072 1097 1080 1097 1077 1085 1099 32 1086 1090 32 1080 1079 1084 1077 1085 1077 1085 1080 1103))))
    ((not (setq xyz (RZ:point-xyz ename)))
      (list nil (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1087 1088 1086 1095 1080 1090 1072 1090 1100 32 1082 1086 1086 1088 1076 1080 1085 1072 1090 1099 32 1090 1086 1095 1082 1080))))
    (T
      (setq newz (/ (RZ:rand-mm rz:min-mm rz:max-mm) 1000.0)
            rz:tx-en ename rz:tx-old xyz rz:tx-text nil)
      ;; Make the annotation BEFORE editing the point; no bare edit on failure.
      (setq rz:tx-text
        (RZ:make-text (list (car xyz) (cadr xyz) newz)
                     (RZ:deviation newz (RZ:get 'design cfg)) cfg))
      (cond
        ((not rz:tx-text) (list nil (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1089 1086 1079 1076 1072 1090 1100 32 1090 1077 1082 1089 1090))))
        ((not (RZ:set-z ename newz)) (list nil (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1080 1079 1084 1077 1085 1080 1090 1100 32 90 32 1090 1086 1095 1082 1080))))
        ((not (and (setq actual (RZ:point-xyz ename))
                   (equal (car actual) (car xyz) 0.00000001)
                   (equal (cadr actual) (cadr xyz) 0.00000001)
                   (equal (caddr actual) newz 0.000000001)))
          (list nil (RZ:ru '(1055 1088 1086 1074 1077 1088 1082 1072 32 1079 1072 1087 1080 1089 1072 1085 1085 1099 1093 32 1082 1086 1086 1088 1076 1080 1085 1072 1090 32 1085 1077 32 1087 1088 1086 1081 1076 1077 1085 1072))))
        (T
          (setq rz:tx-en nil rz:tx-old nil rz:tx-text nil)
          (list T nil))))))

(defun RZ:restore-point (ename xyz / actual)
  (setq actual (RZ:point-xyz ename))
  (if (not (equal actual xyz 0.000000001))
    (RZ:set-z ename (caddr xyz)))
  (equal (RZ:point-xyz ename) xyz 0.000000001))

;;; Restore only an incomplete point/text pair. Completed pairs stay undoable.
(defun RZ:rollback-current (/ result okay)
  (setq okay T)
  (if (and rz:tx-en rz:tx-old)
    (progn
      (setq result
        (vl-catch-all-apply 'RZ:restore-point (list rz:tx-en rz:tx-old)))
      (if (or (vl-catch-all-error-p result) (not result)) (setq okay nil))))
  (if (and okay rz:tx-text (entget rz:tx-text))
    (progn
      (setq result (vl-catch-all-apply 'entdel (list rz:tx-text)))
      (if (or (vl-catch-all-error-p result) (not result)) (setq okay nil))))
  (if okay (setq rz:tx-en nil rz:tx-old nil rz:tx-text nil))
  okay)

(defun RZ:end-undo ()
  (if (and rz:undo-open rz:doc)
    (progn
      (vl-catch-all-apply 'vla-EndUndoMark (list rz:doc))
      (setq rz:undo-open nil))))

;;; V1.2: use native ActiveX SelectOnScreen, NOT ssget.
;;; This is a named COM selection set, always deleted after selection.
;;; Only entity names are retained, so there is no active selection set
;;; while labels and coordinate edits are being made.
;;; All filtering happens AFTER the native selection is completed.

(defun RZ:close-selection ()
  (if rz:vla-sset
    (progn
      (vl-catch-all-apply 'vla-Delete (list rz:vla-sset))
      (vl-catch-all-apply 'vlax-release-object (list rz:vla-sset))
      (setq rz:vla-sset nil)))
  (princ))

(defun RZ:open-selection (doc / sets attempt candidate sname)
  (setq rz:vla-sset nil
        sets (vla-get-SelectionSets doc)
        attempt 0)
  (while (and (< attempt 30) (not rz:vla-sset))
    (setq sname (strcat "RANDZ_TEMP_" (itoa (getvar "MILLISECS"))
                        "_" (itoa attempt))
          candidate (vl-catch-all-apply 'vla-Add (list sets sname)))
    (if (not (vl-catch-all-error-p candidate))
      (setq rz:vla-sset candidate))
    (setq attempt (1+ attempt)))
  rz:vla-sset)

(defun RZ:collect-entities (sset / i n vla-item ename ed entities)
  (setq i 0 n (vla-get-Count sset) entities nil)
  (while (< i n)
    (setq vla-item (vla-Item sset i)
          ename (vlax-vla-object->ename vla-item))
    (if (and ename
             (setq ed (entget ename))
             (member (cdr (assoc 0 ed)) '("POINT" "AECC_COGO_POINT")))
      (setq entities (cons ename entities)))
    (setq i (1+ i)))
  (reverse entities))

(defun RZ:pick-entities (doc / result found)
  (setq rz:select-error nil found nil)
  (if (not (RZ:open-selection doc))
    (setq rz:select-error "Cannot create a native AutoCAD selection set")
    (progn
      (setq result (vl-catch-all-apply 'vla-SelectOnScreen (list rz:vla-sset)))
      (if (vl-catch-all-error-p result)
        (setq rz:select-error (vl-catch-all-error-message result))
        (progn
          (setq result (vl-catch-all-apply 'RZ:collect-entities
                       (list rz:vla-sset)))
          (if (vl-catch-all-error-p result)
            (setq rz:select-error (vl-catch-all-error-message result))
            (setq found result))))))
  ;; An exception or Esc must not leave a COM set in the drawing.
  (RZ:close-selection)
  found)

(defun c:RZ (/ *error* rz:doc rz:undo-open rz:dcl-path rz:dcl-file rz:dcl-id
              rz:vla-sset rz:select-error rz:tx-en rz:tx-old rz:tx-text
              rz:min-mm rz:max-mm cfg selected work count done skipped
              fatal cancelled ename result message)
  (defun *error* (msg)
    (RZ:close-selection)
    (RZ:close-dialog)
    (if (not (RZ:rollback-current))
      (princ "\nTransaction rollback failed. Use UNDO."))
    (RZ:end-undo)
    (setq selected nil work nil)
    (if (and msg (not (wcmatch (strcase msg) "*CANCEL*,*QUIT*,*BREAK*,*ABORT*")))
      (princ (strcat "\nRANDZ: " msg))
      (princ "\nRANDZ cancelled."))
    (if (> done 0)
      (princ (strcat "\nCompleted points: " (itoa done)
                     ". Undo: U or Ctrl+Z.")))
    (princ))

  (setq done 0 skipped 0 fatal nil cancelled nil
        rz:doc (vla-get-ActiveDocument (vlax-get-acad-object)))
  (cond
    ((= 0 (logand 1 (getvar "UNDOCTL")))
       (alert (RZ:ru '(1047 1072 1087 1080 1089 1100 32 1086 1090 1084 1077 1085 1099 32 1086 1090 1082 1083 1102 1095 1077 1085 1072 46 32 1042 1082 1083 1102 1095 1080 32 85 78 68 79 44 32 67 111 110 116 114 111 108 44 32 65 108 108 32 1080 32 1087 1086 1074 1090 1086 1088 1080 32 82 90 46))))
    (T
       (princ (RZ:ru '(10 1042 1099 1073 1077 1088 1080 32 1090 1086 1095 1082 1080 32 1088 1072 1084 1082 1086 1081 32 1080 1083 1080 32 1097 1077 1083 1095 1082 1072 1084 1080 44 32 1079 1072 1074 1077 1088 1096 1080 32 69 110 116 101 114 32 1080 1083 1080 32 1055 1050 1052 32 40 1042 1074 1086 1076 41 58 32)))
       (setq selected (RZ:pick-entities rz:doc))
       (cond
         (rz:select-error
           (princ (strcat (RZ:ru '(10 1054 1096 1080 1073 1082 1072 32 1074 1099 1073 1086 1088 1072 32 1086 1073 1098 1077 1082 1090 1086 1074 58 32)) rz:select-error)))
         ((not selected)
           (princ (RZ:ru '(10 1058 1086 1095 1082 1080 32 1085 1077 32 1085 1072 1081 1076 1077 1085 1099 46 32 1055 1086 1076 1076 1077 1088 1078 1080 1074 1072 1102 1090 1089 1103 32 1086 1073 1098 1077 1082 1090 1099 32 80 79 73 78 84 32 1080 32 1090 1086 1095 1082 1080 32 67 79 71 79 32 67 105 118 105 108 32 51 68 46))))
         (T
           (setq count (length selected))
           (princ (strcat (RZ:ru '(10 1042 1099 1073 1088 1072 1085 1086 32 1090 1086 1095 1077 1082 58 32)) (itoa count)))
           (if (setq cfg (RZ:dialog nil))
             (progn
               (setq *rz:settings* cfg
                     rz:min-mm (RZ:ceil (* 1000.0 (RZ:get 'zmin cfg)))
                     rz:max-mm (RZ:floor (* 1000.0 (RZ:get 'zmax cfg))))
               (RZ:seed)
               (if (= 0 (logand 8 (getvar "UNDOCTL")))
                 (progn
                   (vla-StartUndoMark rz:doc)
                   (setq rz:undo-open T)))
               (if (not (RZ:ensure-layer (RZ:get 'layer cfg)))
                 (alert (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1089 1086 1079 1076 1072 1090 1100 32 1080 1083 1080 32 1086 1090 1082 1088 1099 1090 1100 32 1089 1083 1086 1081 32 1087 1086 1076 1087 1080 1089 1077 1081 46 32 1058 1086 1095 1082 1080 32 1085 1077 32 1080 1079 1084 1077 1085 1077 1085 1099 46)))
                 (progn
                   (setq work selected)
                   (while (and work (not fatal) (not cancelled))
                     (setq ename (car work)
                           result (vl-catch-all-apply 'RZ:apply-one
                                   (list ename cfg)))
                     (if (and (not (vl-catch-all-error-p result)) (car result))
                       (setq done (1+ done))
                       (progn
                         (setq message (if (vl-catch-all-error-p result)
                                         (vl-catch-all-error-message result)
                                         (cadr result)))
                         (if (and (vl-catch-all-error-p result)
                                  (wcmatch (strcase message)
                                          "*CANCEL*,*QUIT*,*BREAK*,*ABORT*"))
                           (setq cancelled T)
                           (setq skipped (1+ skipped)))
                         (if (not (RZ:rollback-current))
                           (setq fatal T))
                         (if (and (not cancelled) (<= skipped 5))
                           (princ (strcat (RZ:ru '(10 1055 1088 1086 1087 1091 1097 1077 1085 1072 32 1090 1086 1095 1082 1072 32))
                              (cdr (assoc 5 (entget ename))) ": " message)))))
                     (setq work (cdr work)))
                   (if fatal (alert (RZ:ru '(1053 1077 32 1091 1076 1072 1083 1086 1089 1100 32 1086 1090 1082 1072 1090 1080 1090 1100 32 1086 1096 1080 1073 1086 1095 1085 1091 1102 32 1090 1086 1095 1082 1091 46 32 1048 1089 1087 1086 1083 1100 1079 1091 1081 32 85 32 1076 1083 1103 32 1086 1090 1084 1077 1085 1099 46))))
                   (if (> skipped 5)
                     (princ (strcat (RZ:ru '(10 1044 1088 1091 1075 1080 1093 32 1087 1088 1086 1087 1091 1097 1077 1085 1085 1099 1093 32 1090 1086 1095 1077 1082 58 32))
                                    (itoa (- skipped 5)))))
                   (princ (strcat
                     (if cancelled (RZ:ru '(10 1054 1087 1077 1088 1072 1094 1080 1103 32 1087 1088 1077 1088 1074 1072 1085 1072 46 32 1048 1079 1084 1077 1085 1077 1085 1086 32 1090 1086 1095 1077 1082 58 32)) (RZ:ru '(10 1043 1086 1090 1086 1074 1086 46 32 1048 1079 1084 1077 1085 1077 1085 1086 32 1090 1086 1095 1077 1082 58 32)))
                     (itoa done) (RZ:ru '(46 32 1055 1088 1086 1087 1091 1097 1077 1085 1086 58 32)) (itoa skipped)))
                   (if (> done 0) (princ (RZ:ru '(46 32 1054 1090 1084 1077 1085 1072 58 32 85 32 1080 1083 1080 32 67 116 114 108 43 90 46))))))
               (RZ:end-undo))
             (princ (RZ:ru '(10 82 65 78 68 90 32 1086 1090 1084 1077 1085 1105 1085 46 32 1058 1086 1095 1082 1080 32 1085 1077 32 1080 1079 1084 1077 1085 1077 1085 1099 46))))))))
  (RZ:close-selection)
  (RZ:close-dialog)
  (RZ:end-undo)
  (setq selected nil work nil)
  (princ))

(defun c:RANDZ () (c:RZ))

(princ (RZ:ru '(10 82 65 78 68 90 32 49 46 50 32 1079 1072 1075 1088 1091 1078 1077 1085 46 32 1050 1086 1084 1072 1085 1076 1072 58 32 82 90 32 40 1080 1083 1080 32 82 65 78 68 90 41 46)))
(princ)
