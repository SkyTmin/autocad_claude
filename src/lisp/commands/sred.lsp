;;; SRED.lsp
;;; Средняя отметка по 2-3 съемочным POINT.
;;; ВАЖНО: этот LISP НЕ СОЗДАЕТ POINT вообще.
;;; Создаются/обновляются только крупные MTEXT-подписи средней отметки.
;;;
;;; Команды:
;;;   SRED    - выбрать съемочные POINT + окружности свай CIRCLE.
;;;   SRED1   - вручную выбрать одну группу POINT.
;;;   SREDSET - изменить радиус поиска, допуск по Z и высоту текста.
;;;
;;; По умолчанию:
;;;   радиус от центра сваи = 1.0 м
;;;   максимальный разброс Z в одной группе = 1.0 м
;;;   высота крупной подписи = 0.15
;;;
;;; Исходные POINT не изменяются и не удаляются.
;;; Старые POINT на слое SRED_POINT игнорируются.

(vl-load-com)

(setq sr:*app* "SRED_AVG_V1")

(if (not (boundp '*sr-radius*)) (setq *sr-radius* 1.0))
(if (not (boundp '*sr-dz*))     (setq *sr-dz* 1.0))
(if (not (boundp '*sr-height*)) (setq *sr-height* 0.15))

(defun sr:xy-dist (a b)
  (sqrt
    (+
      (expt (- (car a) (car b)) 2.0)
      (expt (- (cadr a) (cadr b)) 2.0)
    )
  )
)

(defun sr:mean-point (recs / sx sy sz n p)
  (setq sx 0.0 sy 0.0 sz 0.0 n (float (length recs)))
  (foreach r recs
    (setq p (cadr r))
    (setq sx (+ sx (car p)))
    (setq sy (+ sy (cadr p)))
    (setq sz (+ sz (caddr p)))
  )
  (list (/ sx n) (/ sy n) (/ sz n))
)

(defun sr:z-span (recs / zs)
  (setq zs (mapcar '(lambda (r) (caddr (cadr r))) recs))
  (- (apply 'max zs) (apply 'min zs))
)

(defun sr:fmt3 (v / av whole frac s sign)
  ;; Формат ровно 3 знака, без зависимости от DIMZIN.
  (setq av (abs v))
  (setq whole (fix av))
  (setq frac (fix (+ (* (- av whole) 1000.0) 0.50000001)))
  (if (>= frac 1000)
    (progn
      (setq whole (1+ whole))
      (setq frac 0)
    )
  )
  (setq s (itoa frac))
  (while (< (strlen s) 3)
    (setq s (strcat "0" s))
  )
  (setq sign
    (if (and (< v 0.0) (or (> whole 0) (> frac 0))) "-" "")
  )
  (strcat sign (itoa whole) "." s)
)

(defun sr:same-layer-p (a b)
  (= (strcase (cdr (assoc 8 (caddr a))))
     (strcase (cdr (assoc 8 (caddr b)))))
)

(defun sr:old-generated-point-p (e d)
  (or
    (= (strcase (cdr (assoc 8 d))) "SRED_POINT")
    (assoc -3 (entget e (list sr:*app*)))
  )
)

(defun sr:nearest-circle (rec circles radius / best bestd c d)
  (setq best nil bestd (+ radius 1e-9))
  (foreach c circles
    (setq d (sr:xy-dist (cadr rec) (cadr c)))
    (if (< d bestd)
      (progn
        (setq best c)
        (setq bestd d)
      )
    )
  )
  best
)

(defun sr:split-by-z (recs dz / sorted out group firstz r z)
  (setq sorted
    (vl-sort recs
      '(lambda (a b)
         (< (caddr (cadr a)) (caddr (cadr b)))
       )
    )
  )
  (foreach r sorted
    (setq z (caddr (cadr r)))
    (if (or (null group) (<= (- z firstz) (+ dz 1e-9)))
      (progn
        (if (null group) (setq firstz z))
        (setq group (append group (list r)))
      )
      (progn
        (setq out (append out (list group)))
        (setq group (list r))
        (setq firstz z)
      )
    )
  )
  (if group (setq out (append out (list group))))
  out
)

(defun sr:source-key (group)
  (acad_strlsort
    (mapcar
      '(lambda (r) (cdr (assoc 5 (caddr r))))
      group
    )
  )
)

(defun sr:tag (key)
  (list
    -3
    (append
      (list sr:*app* (cons 1000 "MTEXT"))
      (mapcar '(lambda (h) (cons 1005 h)) key)
    )
  )
)

(defun sr:rich-text (z)
  ;; Arial Bold + underline.
  (strcat "{\\fArial|b1|i0|c204|p34;\\L" (sr:fmt3 z) "}")
)

(defun sr:ensure-layer (name)
  (if (not (tblsearch "LAYER" name))
    (entmake
      (list
        '(0 . "LAYER")
        '(100 . "AcDbSymbolTableRecord")
        '(100 . "AcDbLayerTableRecord")
        (cons 2 name)
        '(70 . 0)
        '(62 . 7)
        '(6 . "Continuous")
      )
    )
  )
  (tblsearch "LAYER" name)
)

(defun sr:layer-usable-p (name / d)
  (if (setq d (tblsearch "LAYER" name))
    (and
      (= 0 (logand 1 (cdr (assoc 70 d))))  ; thawed enough for edit
      (>= (cdr (assoc 62 d)) 0)            ; not off
    )
    T
  )
)

(defun sr:entity-colour (d / aci tc lay ld)
  (setq tc (assoc 420 d))
  (setq aci (cdr (assoc 62 d)))
  (if (or (null aci) (= aci 256))
    (progn
      (setq lay (cdr (assoc 8 d)))
      (setq ld (tblsearch "LAYER" lay))
      (if ld
        (progn
          (setq tc (or tc (assoc 420 ld)))
          (setq aci (abs (cdr (assoc 62 ld))))
        )
      )
    )
  )
  (if (or (null aci) (= aci 0) (= aci 256)) (setq aci 7))
  (if tc
    (list (cons 62 aci) tc)
    (list (cons 62 aci))
  )
)

(defun sr:group-colour (group / c)
  (setq c (sr:entity-colour (caddr (car group))))
  (if
    (vl-every
      '(lambda (r)
         (equal c (sr:entity-colour (caddr r)))
       )
      group
    )
    c
    (list '(62 . 7))
  )
)

(defun sr:existing-labels (/ ss i e d xd handles result p)
  (if
    (setq ss
      (ssget "_X"
        (list
          '(0 . "MTEXT")
          (list -3 (list sr:*app*))
        )
      )
    )
    (progn
      (setq i 0)
      (repeat (sslength ss)
        (setq e (ssname ss i))
        (setq i (1+ i))
        (setq d (entget e (list sr:*app*)))
        (setq xd (cdr (cadr (assoc -3 d))))
        (setq handles nil)
        (foreach p xd
          (if (= (car p) 1005)
            (setq handles (cons (cdr p) handles))
          )
        )
        (setq result
          (cons
            (list (acad_strlsort handles) e)
            result
          )
        )
      )
    )
  )
  result
)

(defun sr:find-existing (key labels / hit x)
  (foreach x labels
    (if (equal key (car x))
      (setq hit (cadr x))
    )
  )
  hit
)

(defun sr:put (code value data / old)
  (if (setq old (assoc code data))
    (subst (cons code value) old data)
    (append data (list (cons code value)))
  )
)

(defun sr:update-mtext (e pos z h colour / d p)
  (setq d (entget e '("*")))
  (setq d (sr:put 10 pos d))
  (setq d (sr:put 40 h d))
  (setq d (sr:put 1 (sr:rich-text z) d))
  (setq d
    (vl-remove-if
      '(lambda (x) (member (car x) '(62 420 430)))
      d
    )
  )
  (setq d (append d colour))
  (if (entmod d)
    (progn
      (entupd e)
      e
    )
  )
)

(defun sr:create-mtext (pos z h colour key)
  ;; Здесь создаётся ТОЛЬКО MTEXT. POINT не создаётся.
  (entmakex
    (append
      (list
        '(0 . "MTEXT")
        '(100 . "AcDbEntity")
        '(8 . "SRED_OTM")
      )
      colour
      (list
        '(100 . "AcDbMText")
        (cons 10 pos)
        (cons 40 h)
        '(41 . 0.0)
        '(71 . 4)
        '(72 . 1)
        (cons 1 (sr:rich-text z))
        '(7 . "Standard")
        '(210 0.0 0.0 1.0)
        '(11 1.0 0.0 0.0)
        (sr:tag key)
      )
    )
  )
)

(defun sr:label-pos (centre offset-index)
  (list
    (+ (car centre) *sr-radius* (* 0.5 *sr-height*))
    (+ (cadr centre) (* offset-index 2.0 *sr-height*))
    0.0
  )
)

(defun sr:valid-free-group-p (g / m)
  (and
    (>= (length g) 2)
    (<= (length g) 3)
    (<= (sr:z-span g) (+ *sr-dz* 1e-9))
    (setq m (sr:mean-point g))
    (vl-every
      '(lambda (r)
         (<= (sr:xy-dist (cadr r) m) (+ *sr-radius* 1e-9))
       )
      g
    )
  )
)

(defun sr:connected-components (records / pending result queue group cur rest r)
  ;; Без окружностей: компоненты по близости, слою и Z.
  (setq pending records)
  (while pending
    (setq queue (list (car pending)))
    (setq pending (cdr pending))
    (setq group nil)

    (while queue
      (setq cur (car queue))
      (setq queue (cdr queue))
      (setq group (cons cur group))
      (setq rest nil)

      (foreach r pending
        (if
          (and
            (sr:same-layer-p cur r)
            (<= (sr:xy-dist (cadr cur) (cadr r))
                (+ (* 2.0 *sr-radius*) 1e-9))
            (<=
              (abs
                (- (caddr (cadr cur))
                   (caddr (cadr r))))
              (+ *sr-dz* 1e-9)
            )
          )
          (setq queue (cons r queue))
          (setq rest (cons r rest))
        )
      )
      (setq pending (reverse rest))
    )
    (setq result (cons (reverse group) result))
  )
  (reverse result)
)

(defun sr:build-plans-with-circles (records circles / buckets rec c key old groups g plans)
  ;; bucket = (key centre records)
  (foreach rec records
    (if (setq c (sr:nearest-circle rec circles *sr-radius*))
      (progn
        (setq key
          (list
            (car c)
            (strcase (cdr (assoc 8 (caddr rec))))
          )
        )
        (if (setq old (assoc key buckets))
          (setq buckets
            (subst
              (list key (cadr c) (append (caddr old) (list rec)))
              old
              buckets
            )
          )
          (setq buckets
            (cons
              (list key (cadr c) (list rec))
              buckets
            )
          )
        )
      )
    )
  )

  (foreach b (reverse buckets)
    (setq groups (sr:split-by-z (caddr b) *sr-dz*))
    (foreach g groups
      (if (and (>= (length g) 2) (<= (length g) 3))
        (setq plans (append plans (list (list g (cadr b)))))
      )
    )
  )
  plans
)

(defun sr:build-plans-free (records / comps g plans)
  (setq comps (sr:connected-components records))
  (foreach g comps
    (if (sr:valid-free-group-p g)
      (setq plans
        (append plans (list (list g (sr:mean-point g))))
      )
    )
  )
  plans
)

(defun sr:process-plan (plan labels offset-index / g centre mean key colour old pos)
  (setq g (car plan))
  (setq centre (cadr plan))
  (setq mean (sr:mean-point g))
  (setq key (sr:source-key g))
  (setq colour (sr:group-colour g))
  (setq old (sr:find-existing key labels))
  (setq pos (sr:label-pos centre offset-index))

  (if old
    (if (sr:update-mtext old pos (caddr mean) *sr-height* colour)
      'updated
      nil
    )
    (if (sr:create-mtext pos (caddr mean) *sr-height* colour key)
      'created
      nil
    )
  )
)

(defun sr:run (manual / *error* ss i e d records circles centre plans labels
                       p result created updated n offset-index undo-open)

  (defun *error* (msg)
    (if undo-open
      (progn
        (command-s "_.UNDO" "_End")
        (setq undo-open nil)
      )
    )
    (if (and msg (not (wcmatch (strcase msg) "*CANCEL*,*QUIT*,*EXIT*")))
      (princ (strcat "\nSRED ошибка: " msg))
      (princ "\nSRED отменён.")
    )
    (princ)
  )

  (setq created 0 updated 0 offset-index 0)

  (if manual
    (princ "\nВыбери 2 или 3 исходные точки одной группы: ")
    (princ "\nВыбери исходные точки и окружности свай, затем Enter: ")
  )

  (setq ss
    (ssget
      (if manual
        '((0 . "POINT"))
        '((0 . "POINT,CIRCLE"))
      )
    )
  )

  (if (null ss)
    (progn
      (princ "\nНичего не выбрано.")
      (princ)
    )
    (progn
      (setq i 0)
      (repeat (sslength ss)
        (setq e (ssname ss i))
        (setq i (1+ i))
        (setq d (entget e))

        (cond
          (
            (= (cdr (assoc 0 d)) "POINT")
            ;; Никогда не используем старые сгенерированные средние POINT.
            (if (not (sr:old-generated-point-p e d))
              (setq records
                (append
                  records
                  (list (list e (cdr (assoc 10 d)) d))
                )
              )
            )
          )
          (
            (= (cdr (assoc 0 d)) "CIRCLE")
            (setq centre (trans (cdr (assoc 10 d)) e 0))
            (setq circles
              (append
                circles
                (list (list e centre d))
              )
            )
          )
        )
      )

      (cond
        (
          (< (length records) 2)
          (princ "\nНужно минимум 2 исходные точки.")
        )
        (
          (not (sr:layer-usable-p "SRED_OTM"))
          (princ "\nСлой SRED_OTM выключен/заморожен/заблокирован. Сначала разблокируй его.")
        )
        (
          T
          (if manual
            (setq plans
              (list
                (list records (sr:mean-point records))
              )
            )
            (if circles
              (setq plans (sr:build-plans-with-circles records circles))
              (setq plans (sr:build-plans-free records))
            )
          )

          (if (null plans)
            (princ "\nПодходящих групп по 2-3 точки не найдено.")
            (progn
              (command-s "_.UNDO" "_Begin")
              (setq undo-open T)

              (sr:ensure-layer "SRED_OTM")
              (if (not (tblsearch "APPID" sr:*app*))
                (regapp sr:*app*)
              )

              (setq labels (sr:existing-labels))

              (foreach p plans
                (setq result (sr:process-plan p labels offset-index))
                (setq offset-index (1+ offset-index))

                (cond
                  ((eq result 'created)
                    (setq created (1+ created))
                  )
                  ((eq result 'updated)
                    (setq updated (1+ updated))
                  )
                )

                (setq n (sr:mean-point (car p)))
                (princ
                  (strcat
                    "\n  "
                    (itoa (length (car p)))
                    " точки -> "
                    (sr:fmt3 (caddr n))
                  )
                )
              )

              (command-s "_.UNDO" "_End")
              (setq undo-open nil)

              (princ
                (strcat
                  "\nГотово. Новых подписей: "
                  (itoa created)
                  ", обновлено: "
                  (itoa updated)
                  ". POINT не создавались."
                )
              )
            )
          )
        )
      )
    )
  )
  (princ)
)

(defun c:SRED ()
  (sr:run nil)
)

(defun c:SRED1 ()
  (sr:run T)
)

(defun c:SREDSET (/ v)
  (princ "\nНастройки SRED. Enter = оставить текущее значение.")

  (initget 6)
  (if
    (setq v
      (getreal
        (strcat
          "\nРадиус поиска от центра сваи <"
          (sr:fmt3 *sr-radius*)
          ">: "
        )
      )
    )
    (setq *sr-radius* v)
  )

  (initget 6)
  (if
    (setq v
      (getreal
        (strcat
          "\nМаксимальный разброс Z внутри группы <"
          (sr:fmt3 *sr-dz*)
          ">: "
        )
      )
    )
    (setq *sr-dz* v)
  )

  (initget 6)
  (if
    (setq v
      (getreal
        (strcat
          "\nВысота крупной подписи <"
          (sr:fmt3 *sr-height*)
          ">: "
        )
      )
    )
    (setq *sr-height* v)
  )

  (princ "\nНастройки сохранены до закрытия AutoCAD.")
  (princ)
)

(princ "\nSRED загружен. Команды: SRED, SRED1, SREDSET. POINT не создаются.")
(princ)
