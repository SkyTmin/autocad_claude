;;; ===========================================================================
;;;  MarkRect.lsp  -  рамки-метки "надо исправить / готово" для AutoCAD / Civil 3D
;;;
;;;  Красная рамка = надо исправить, зелёная = готово.
;;;
;;;  Рамки НЕ являются частью чертежа:
;;;   - не печатаются (слой непечатаемый);
;;;   - не сохраняются в DWG: перед сохранением лисп убирает рамки, свой слой
;;;     и свою регистрацию из чертежа, после сохранения рисует их обратно;
;;;   - их появление, щелчки и удаление не помечают чертёж как изменённый.
;;;  Координаты рамок лежат в файле *mk-file* (общие для всех чертежей),
;;;  статусы (какие рамки зелёные) - в файле status.txt рядом, отдельно
;;;  для каждого чертежа (по полному пути к файлу).
;;;
;;;  Рамки, нарисованные в листе, ставятся во ВСЕ листы чертежа.
;;;  Рамки, нарисованные в Модели, ставятся только в Модель.
;;;
;;;  Команды:
;;;    MK       - включить / выключить (главная кнопка)
;;;    MKADD    - нарисовать новую рамку (запоминается сразу)
;;;    MKEDIT   - открыть замок: двигать, тянуть, удалять рамки
;;;    MKLOCK   - сохранить правки из текущего листа и закрыть замок
;;;    MKRESET  - сбросить все рамки чертежа в красный
;;;    MKT      - переключать цвет указанием (запасной вариант клика)
;;;    MKSYNC   - вернуть рамки к сохранённым в файле
;;;    MKHELP   - справка
;;;
;;;  При закрытом замке просто щёлкни по рамке (без команды) - цвет сменится.
;;; ===========================================================================

(vl-load-com)

;;; ----------------------------- НАСТРОЙКИ ------------------------------------
;;; Слой для рамок. Не печатается и не сохраняется в чертеже.
(setq *mk-layer* "MARK_PRAVKI")
;;; Файл, где хранятся координаты рамок. Можно указать свой путь, например
;;; (setq *mk-file* "D:\\Rabota\\MarkRect\\marks.txt") - путь лучше латиницей.
;;; Файл статусов status.txt будет лежать в той же папке.
(setq *mk-file*
  (strcat (cond ((getenv "APPDATA")) ((getvar "ROAMABLEROOTPREFIX")))
          "\\MarkRect\\marks.txt"))
;;; Толщина линии рамки в листе (глобальная ширина полилинии, мм листа)
(setq *mk-width-ps* 0.5)
;;; Цвета: 1 - красный, 3 - зелёный
(setq *mk-red* 1)
(setq *mk-green* 3)
;;; ---------------------------------------------------------------------------

(setq *mk-app* "MARKRECT")
(setq *mk-stfile* (strcat (vl-filename-directory *mk-file*) "\\status.txt"))

;;; ===================== служебные функции ===================================

(defun mk:doc () (vla-get-activedocument (vlax-get-acad-object)))

;;; Вкл/выкл и замок хранятся в реестре AutoCAD - общие для всех чертежей
(defun mk:on-p ()     (/= (getenv "MarkRectOn") "0"))
(defun mk:locked-p () (/= (getenv "MarkRectLock") "0"))

(defun mk:split (s d / p r)
  (while (setq p (vl-string-search d s))
    (setq r (cons (substr s 1 p) r)
          s (substr s (+ p 1 (strlen d)))))
  (reverse (cons s r)))

(defun mk:mkdirs (dir / parent)
  (if (and dir (/= dir "") (not (vl-file-directory-p dir)))
    (progn
      (setq parent (vl-filename-directory dir))
      (if (and parent (/= parent "") (/= parent dir)) (mk:mkdirs parent))
      (vl-mkdir dir))))

;;; Выполнить функцию так, чтобы чертёж не стал "изменённым"
(defun mk:quietly (mk$q / mk$r)
  (if acad-push-dbmod (acad-push-dbmod))
  (setq mk$r (vl-catch-all-apply mk$q nil))
  (if acad-pop-dbmod (acad-pop-dbmod))
  (if (vl-catch-all-error-p mk$r)
    (progn
      (princ (strcat "\nMarkRect ошибка: " (vl-catch-all-error-message mk$r)))
      nil)
    mk$r))

;;; ===================== файл координат =======================================
;;; Запись рамки: (id space x1 y1 x2 y2), space = "P" (лист) или "M" (модель)

(defun mk:norm (r / x1 y1 x2 y2)
  (setq x1 (nth 2 r) y1 (nth 3 r) x2 (nth 4 r) y2 (nth 5 r))
  (list (car r) (cadr r) (min x1 x2) (min y1 y2) (max x1 x2) (max y1 y2)))

(defun mk:parse (l / p)
  (setq l (vl-string-trim " \t\r\n" l))
  (if (and (/= l "")
           (/= (substr l 1 1) "#")
           (= (length (setq p (mk:split l ";"))) 6)
           (member (strcase (cadr p)) '("P" "M")))
    (mk:norm (list (car p) (strcase (cadr p))
                   (atof (nth 2 p)) (atof (nth 3 p))
                   (atof (nth 4 p)) (atof (nth 5 p))))))

(defun mk:read (/ f l r res)
  (if (and (findfile *mk-file*) (setq f (open *mk-file* "r")))
    (progn
      (while (setq l (read-line f))
        (if (setq r (mk:parse l)) (setq res (cons r res))))
      (close f)))
  (reverse res))

(defun mk:write (recs / f)
  (mk:mkdirs (vl-filename-directory *mk-file*))
  (if (setq f (open *mk-file* "w"))
    (progn
      (write-line "# MarkRect: id;space(P=layout,M=model);x1;y1;x2;y2" f)
      (foreach r recs
        (write-line
          (strcat (car r) ";" (cadr r)
                  ";" (rtos (nth 2 r) 2 8) ";" (rtos (nth 3 r) 2 8)
                  ";" (rtos (nth 4 r) 2 8) ";" (rtos (nth 5 r) 2 8))
          f))
      (close f)
      T)
    (progn
      (princ (strcat "\nMarkRect: не могу записать файл " *mk-file*))
      nil)))

(defun mk:next-id (recs)
  (1+ (apply 'max (cons 0 (mapcar '(lambda (r) (atoi (car r))) recs)))))

;;; ===================== файл статусов ========================================
;;; Строка: ПУТЬ_К_ЧЕРТЕЖУ|ЛИСТ|id  - значит эта рамка на этом листе зелёная.

(defun mk:norm-path (s) (strcase (vl-string-translate "/" "\\" s)))

(defun mk:doc-key ()
  (if (= (getvar "DWGTITLED") 1)
    (mk:norm-path (strcat (getvar "DWGPREFIX") (getvar "DWGNAME")))
    (strcat "*NEW*" (strcase (getvar "DWGNAME")))))

(defun mk:st-read (/ f l p res)
  (if (and (findfile *mk-stfile*) (setq f (open *mk-stfile* "r")))
    (progn
      (while (setq l (read-line f))
        (if (= (length (setq p (mk:split l "|"))) 3) (setq res (cons p res))))
      (close f)))
  (reverse res))

(defun mk:st-write (lst / f)
  (mk:mkdirs (vl-filename-directory *mk-stfile*))
  (if (setq f (open *mk-stfile* "w"))
    (progn
      (foreach p lst
        (write-line (strcat (car p) "|" (cadr p) "|" (caddr p)) f))
      (close f))))

;;; Зелёные рамки чертежа: (("ЛИСТ" . "id") ...)
(defun mk:st-greens (key)
  (mapcar '(lambda (p) (cons (cadr p) (caddr p)))
          (vl-remove-if-not '(lambda (p) (= (car p) key)) (mk:st-read))))

;;; Запомнить статусы текущего чертежа так, как они сейчас на экране
(defun mk:st-store (/ key lst)
  (setq key (mk:doc-key)
        lst (vl-remove-if '(lambda (p) (= (car p) key)) (mk:st-read)))
  (foreach m (mk:all-markers)
    (if (= (vla-get-color (vlax-ename->vla-object (car m))) *mk-green*)
      (setq lst (append lst (list (list key (caddr m) (cadr m)))))))
  (mk:st-write lst))

;;; "Сохранить как" - статусы переезжают под новое имя файла
(defun mk:st-migrate (old new / lst add)
  (if (and old new (/= old new))
    (progn
      (setq lst (vl-remove-if '(lambda (p) (= (car p) new)) (mk:st-read)))
      (foreach p lst
        (if (= (car p) old)
          (setq add (cons (list new (cadr p) (caddr p)) add))))
      (if (= (substr old 1 5) "*NEW*")
        (setq lst (vl-remove-if '(lambda (p) (= (car p) old)) lst)))
      (mk:st-write (append lst (reverse add))))))

;;; ===================== слой =================================================

(defun mk:regapp ()
  (if (not (tblsearch "APPID" *mk-app*)) (regapp *mk-app*)))

(defun mk:layer (/ lays lay)
  (setq lays (vla-get-layers (mk:doc))
        lay  (vl-catch-all-apply 'vla-item (list lays *mk-layer*)))
  (if (vl-catch-all-error-p lay)
    (progn
      (setq lay (vla-add lays *mk-layer*))
      (vla-put-color lay *mk-red*)
      (vla-put-plottable lay :vlax-false)
      (vl-catch-all-apply 'vla-put-description
                          (list lay "Метки правок MarkRect, не печатается и не сохраняется"))))
  lay)

;;; Привести слой к текущему состоянию: вкл/выкл и замок
(defun mk:apply-state (/ lay on lk)
  (setq lay (mk:layer)
        on  (if (mk:on-p) :vlax-true :vlax-false)
        lk  (if (mk:locked-p) :vlax-true :vlax-false))
  (if (not (eq (vla-get-layeron lay) on))
    (vl-catch-all-apply 'vla-put-layeron (list lay on)))
  (if (not (eq (vla-get-lock lay) lk))
    (vl-catch-all-apply 'vla-put-lock (list lay lk)))
  lay)

;;; Выполнить функцию при временно открытом слое
(defun mk:unlocked (mk$fn / mk$lay mk$was mk$res)
  (setq mk$lay (mk:layer)
        mk$was (vla-get-lock mk$lay))
  (if (eq mk$was :vlax-true) (vla-put-lock mk$lay :vlax-false))
  (setq mk$res (vl-catch-all-apply mk$fn nil))
  (if (eq mk$was :vlax-true) (vla-put-lock mk$lay :vlax-true))
  (if (vl-catch-all-error-p mk$res)
    (progn
      (princ (strcat "\nMarkRect ошибка: " (vl-catch-all-error-message mk$res)))
      nil)
    mk$res))

;;; ===================== рамки (объекты) ======================================

(defun mk:get-id (e / x)
  (if (setq x (cdr (assoc -3 (entget e (list *mk-app*)))))
    (cdr (assoc 1000 (cdr (assoc *mk-app* x))))))

(defun mk:set-id (e id / ed)
  (setq ed (vl-remove-if '(lambda (x) (= (car x) -3)) (entget e)))
  (entmod (append ed (list (list -3 (list *mk-app* (cons 1000 id)))))))

(defun mk:marker-p (e / ed)
  (and e
       (setq ed (entget e))
       (= (cdr (assoc 0 ed)) "LWPOLYLINE")
       (= (strcase (cdr (assoc 8 ed))) (strcase *mk-layer*))
       (mk:get-id e)))

;;; Габарит полилинии по вершинам: (xmin ymin xmax ymax)
(defun mk:ent-box (e / pts)
  (setq pts (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) (entget e))))
  (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
        (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts))))

(defun mk:same-box (e r)
  (and (= (cdr (assoc 90 (entget e))) 4)
       (equal (mk:ent-box e) (list (nth 2 r) (nth 3 r) (nth 4 r) (nth 5 r)) 1e-5)))

(defun mk:pts (r / a)
  (setq a (vlax-make-safearray vlax-vbDouble '(0 . 7)))
  (vlax-safearray-fill a (list (nth 2 r) (nth 3 r)  (nth 4 r) (nth 3 r)
                               (nth 4 r) (nth 5 r)  (nth 2 r) (nth 5 r)))
  a)

;;; Создать рамку в блоке листа/модели
(defun mk:make (blk r col / o)
  (setq o (vla-addlightweightpolyline blk (mk:pts r)))
  (vla-put-closed o :vlax-true)
  (vla-put-layer o *mk-layer*)
  (vla-put-color o col)
  (vl-catch-all-apply 'vla-put-lineweight (list o 50))
  (if (= (cadr r) "P") (vla-put-constantwidth o *mk-width-ps*))
  (mk:set-id (vlax-vla-object->ename o) (car r))
  o)

;;; Все рамки чертежа: ((ename id ИМЯ_ЛИСТА) ...)
(defun mk:all-markers (/ ss i e res)
  (if (and (tblsearch "APPID" *mk-app*)
           (setq ss (ssget "_X" (list '(0 . "LWPOLYLINE")
                                      (cons 8 *mk-layer*)
                                      (list -3 (list *mk-app*))))))
    (repeat (setq i (sslength ss))
      (setq e (ssname ss (setq i (1- i))))
      (setq res (cons (list e (mk:get-id e) (strcase (cdr (assoc 410 (entget e))))) res))))
  res)

;;; Синхронизация чертежа с файлом.
;;; strict = T : лишние рамки удаляются, сдвинутые возвращаются на место.
;;; strict = nil : только дорисовываются недостающие.
(defun mk:sync-core (recs strict / marks greens lo tab sp blk mine kept r col)
  (setq marks  (mk:all-markers)
        greens (mk:st-greens (mk:doc-key)))
  (vlax-for lo (vla-get-layouts (mk:doc))
    (setq tab  (strcase (vla-get-name lo))
          sp   (if (= tab "MODEL") "M" "P")
          blk  (vla-get-block lo)
          mine nil
          kept nil)
    (foreach m marks
      (if (= (caddr m) tab) (setq mine (cons (cons (cadr m) (car m)) mine))))
    ;; рамки, которые уже есть на этом листе
    (foreach m mine
      (setq r (assoc (car m) recs))
      (cond
        ((and r (= (cadr r) sp) (not (assoc (car m) kept)))
         (setq kept (cons m kept))
         (if (and strict (not (mk:same-box (cdr m) r)))
           (progn
             (setq col (vla-get-color (vlax-ename->vla-object (cdr m))))
             (entdel (cdr m))
             (mk:make blk r col))))
        (strict (entdel (cdr m)))))
    ;; недостающие - цвет берём из файла статусов
    (foreach r recs
      (if (and (= (cadr r) sp) (not (assoc (car r) kept)))
        (mk:make blk r (if (member (cons tab (car r)) greens) *mk-green* *mk-red*)))))
  T)

(defun mk:sync (recs strict)
  (if (or (mk:on-p) (tblsearch "LAYER" *mk-layer*))
    (mk:quietly
      (function (lambda ()
        (mk:regapp)
        (mk:apply-state)
        (if (mk:on-p)
          (mk:unlocked (function (lambda () (mk:sync-core recs strict)))))))))
  (princ))

(defun mk:quiet-sync ()
  (vl-catch-all-apply 'mk:sync (list (mk:read) (mk:locked-p)))
  (princ))

;;; Убрать из чертежа всё своё: рамки, слой, регистрацию (перед сохранением)
(defun mk:strip (/ ss i lay)
  (if (tblsearch "LAYER" *mk-layer*)
    (progn
      (setq lay (mk:layer))
      (vl-catch-all-apply 'vla-put-lock (list lay :vlax-false))
      (if (setq ss (ssget "_X" (list (cons 8 *mk-layer*))))
        (repeat (setq i (sslength ss))
          (entdel (ssname ss (setq i (1- i))))))
      (vl-catch-all-apply 'vla-delete (list lay))))
  (if (tblsearch "APPID" *mk-app*)
    (vl-catch-all-apply
      (function (lambda ()
        (vla-delete (vla-item (vla-get-registeredapplications (mk:doc)) *mk-app*))))
      nil))
  (princ))

;;; Сколько осталось на текущем листе
(defun mk:report (/ tab red all)
  (setq tab (strcase (getvar "CTAB")) red 0 all 0)
  (foreach m (mk:all-markers)
    (if (= (caddr m) tab)
      (progn
        (setq all (1+ all))
        (if (/= (vla-get-color (vlax-ename->vla-object (car m))) *mk-green*)
          (setq red (1+ red))))))
  (princ (strcat "\nMarkRect: на этом листе осталось исправить "
                 (itoa red) " из " (itoa all)
                 (if (and (= red 0) (> all 0)) ". Всё готово!" ".")))
  (princ))

(defun mk:toggle (e / o)
  (setq o (vlax-ename->vla-object e))
  (mk:quietly
    (function (lambda ()
      (mk:unlocked
        (function (lambda ()
          (vla-put-color o (if (= (vla-get-color o) *mk-green*) *mk-red* *mk-green*)))))
      (mk:st-store))))
  (mk:report))

;;; ===================== реакторы ============================================

;;; Щелчок по рамке без команды
(defun mk:cb-pick (rea args / ss e)
  (if (and (not *mk-busy*)
           (mk:on-p)
           (mk:locked-p)
           (= (getvar "CMDACTIVE") 0))
    (progn
      (setq ss (cadr (ssgetfirst)))
      (if (and ss
               (= (sslength ss) 1)
               (mk:marker-p (setq e (ssname ss 0))))
        (progn
          (setq *mk-busy* T)
          (vl-catch-all-apply 'sssetfirst (list nil nil))
          (vl-catch-all-apply 'mk:toggle (list e))
          (setq *mk-busy* nil)))))
  (princ))

;;; Переход на другой лист - дорисовать / поправить рамки
(defun mk:cb-layout (rea args)
  (if (or *mk-restore* (and (mk:on-p) (mk:locked-p)))
    (progn (setq *mk-restore* nil) (mk:quiet-sync)))
  (princ))

;;; Перед сохранением - убрать рамки из чертежа
(defun mk:cb-beginsave (rea args)
  (setq *mk-savekey* (mk:doc-key))
  (if (and (not (mk:locked-p)) (mk:all-markers))
    (princ "\nMarkRect: замок открыт. Правки рамок, не сохранённые через MKLOCK, сбросятся."))
  (vl-catch-all-apply 'mk:strip nil)
  (setq *mk-restore* T)
  (princ))

;;; Сохранение прошло - если имя файла поменялось, перенести статусы
(defun mk:cb-savedone (rea args / nm)
  (setq nm (car args))
  (vl-catch-all-apply 'mk:st-migrate
    (list *mk-savekey* (if (= (type nm) 'STR) (mk:norm-path nm) (mk:doc-key))))
  (princ))

;;; Команда закончилась - если было сохранение, вернуть рамки
(defun mk:cb-cmdend (rea args)
  (if *mk-restore*
    (progn (setq *mk-restore* nil) (mk:quiet-sync)))
  (princ))

;;; ===================== команды =============================================

(defun c:MK ()
  (setenv "MarkRectOn" (if (mk:on-p) "0" "1"))
  (if (mk:on-p)
    (progn
      (mk:sync (mk:read) (mk:locked-p))
      (princ "\nMarkRect: ВКЛЮЧЕНО.")
      (mk:report))
    (progn
      (mk:sync nil nil)
      (princ "\nMarkRect: ВЫКЛЮЧЕНО. Рамки скрыты, щелчки не работают.")))
  (princ))

(defun c:MKADD (/ p1 p2 recs sp r n)
  (if (not (mk:on-p)) (setenv "MarkRectOn" "1"))
  (if (and (= (getvar "TILEMODE") 0) (/= (getvar "CVPORT") 1))
    (command "_.PSPACE"))
  (setq sp (if (= (strcase (getvar "CTAB")) "MODEL") "M" "P")
        n  0)
  (while (and (setq p1 (getpoint "\nПервый угол рамки <Enter - закончить>: "))
              (setq p2 (getcorner p1 "\nПротивоположный угол: ")))
    (setq p1 (trans p1 1 0)
          p2 (trans p2 1 0))
    (if (or (equal (car p1) (car p2) 1e-9) (equal (cadr p1) (cadr p2) 1e-9))
      (princ "\nРамка нулевого размера, пропускаю.")
      (progn
        (setq recs (mk:read)
              r    (mk:norm (list (itoa (mk:next-id recs)) sp
                                  (car p1) (cadr p1) (car p2) (cadr p2))))
        (if (mk:write (append recs (list r)))
          (progn
            (setq r (last (mk:read)) n (1+ n))
            (if (mk:locked-p)
              (mk:sync (mk:read) T)
              (mk:sync (list r) nil)))))))
  (if (> n 0)
    (progn
      (princ (strcat "\nMarkRect: добавлено и запомнено рамок: " (itoa n)))
      (mk:report)))
  (princ))

(defun c:MKEDIT ()
  (setenv "MarkRectOn" "1")
  (setenv "MarkRectLock" "0")
  (mk:sync nil nil)
  (princ (strcat
    "\nMarkRect: ЗАМОК ОТКРЫТ."
    "\n  Двигай и растягивай рамки обычными командами или ручками, лишние удаляй."
    "\n  Новые: MKADD или RECTANG на слое " *mk-layer* "."
    "\n  Щелчок по рамке сейчас просто выделяет её, цвет не меняет."
    "\n  Закончил - MKLOCK, находясь на этом же листе."
    "\n  Не сохраняй чертёж до MKLOCK: правки рамок сбросятся."))
  (princ))

(defun c:MKLOCK (/ tab sp recs other n0 nid ss i e ed b id o used mine ok)
  (setq tab   (strcase (getvar "CTAB"))
        sp    (if (= tab "MODEL") "M" "P")
        recs  (mk:read)
        other (vl-remove-if '(lambda (r) (= (cadr r) sp)) recs)
        n0    (- (length recs) (length other))
        nid   (mk:next-id recs))
  ;; собрать все полилинии слоя на текущем листе
  (mk:quietly
    (function (lambda ()
      (mk:regapp)
      (mk:layer)
      (mk:unlocked
        (function (lambda ()
          (if (setq ss (ssget "_X" (list '(0 . "LWPOLYLINE") (cons 8 *mk-layer*))))
            (repeat (setq i (sslength ss))
              (setq e  (ssname ss (setq i (1- i)))
                    ed (entget e))
              (if (= (strcase (cdr (assoc 410 ed))) tab)
                (progn
                  (setq b (mk:ent-box e))
                  (if (and (> (- (caddr b) (car b)) 1e-6)
                           (> (- (cadddr b) (cadr b)) 1e-6))
                    (progn
                      (setq id (mk:get-id e)
                            o  (vlax-ename->vla-object e))
                      (if (or (null id) (member id used))
                        (progn
                          (setq id  (itoa nid)
                                nid (1+ nid))
                          (mk:set-id e id)))
                      (if (not (member (vla-get-color o) (list *mk-red* *mk-green*)))
                        (vla-put-color o *mk-red*))
                      (setq used (cons id used)
                            mine (cons (cons id (cons sp b)) mine))))))))))))))
  (setq ok T)
  (if (and (> n0 0) (null mine))
    (progn
      (initget "Да Нет")
      (setq ok (= (getkword (strcat "\nНа этом листе нет ни одной рамки. Удалить из памяти все "
                                    (itoa n0) " рамок? [Да/Нет] <Нет>: "))
                  "Да"))))
  (if ok
    (if (mk:write (append other (reverse mine)))
      (progn
        (setenv "MarkRectOn" "1")
        (setenv "MarkRectLock" "1")
        (mk:sync (mk:read) T)
        (mk:quietly (function mk:st-store))
        (princ (strcat "\nMarkRect: запомнено рамок: " (itoa (length mine))
                       ". ЗАМОК ЗАКРЫТ."))
        (mk:report)))
    (princ "\nMarkRect: отменено, ничего не сохранено. Замок по-прежнему открыт."))
  (princ))

(defun c:MKRESET (/ k)
  (initget "Да Нет")
  (setq k (getkword "\nСбросить ВСЕ рамки этого чертежа в красный? [Да/Нет] <Нет>: "))
  (if (= k "Да")
    (progn
      (mk:quietly
        (function (lambda ()
          (mk:unlocked
            (function (lambda ()
              (foreach m (mk:all-markers)
                (vla-put-color (vlax-ename->vla-object (car m)) *mk-red*)))))
          (mk:st-store))))
      (princ "\nMarkRect: все рамки снова красные.")
      (mk:report)))
  (princ))

(defun c:MKT (/ e)
  (while (setq e (car (entsel "\nУкажи рамку <Enter - выход>: ")))
    (if (mk:marker-p e)
      (mk:toggle e)
      (princ "\nЭто не рамка MarkRect.")))
  (princ))

(defun c:MKSYNC ()
  (mk:sync (mk:read) T)
  (princ "\nMarkRect: рамки приведены к сохранённым в файле.")
  (mk:report))

(defun c:MKHELP ()
  (princ (strcat
    "\n--- MarkRect ---"
    "\n  MK      - включить / выключить"
    "\n  MKADD   - нарисовать новую рамку"
    "\n  MKEDIT  - открыть замок (двигать / удалять рамки)"
    "\n  MKLOCK  - сохранить правки и закрыть замок"
    "\n  MKRESET - все рамки в красный"
    "\n  MKT     - переключать цвет указанием"
    "\n  MKSYNC  - вернуть рамки к сохранённым"
    "\n  Щелчок по рамке (замок закрыт) - красный / зелёный."
    "\n  Рамки не печатаются и не сохраняются в чертеже."
    "\n  Файл рамок:    " *mk-file*
    "\n  Файл статусов: " *mk-stfile*
    "\n  Сейчас: " (if (mk:on-p) "включено" "выключено")
    ", " (if (mk:locked-p) "замок закрыт" "замок открыт")))
  (princ))

;;; ===================== запуск при загрузке =================================

(foreach r (cons *mk-reactor* *mk-reactors*)   ; *mk-reactor* - от первой версии
  (if r (vl-catch-all-apply 'vlr-remove (list r))))
(setq *mk-reactor* nil)
(setq *mk-busy* nil
      *mk-restore* nil)
(setq *mk-reactors*
  (list
    (vlr-miscellaneous-reactor "MarkRect"
      '((:vlr-pickfirstModified . mk:cb-pick)
        (:vlr-layoutSwitched    . mk:cb-layout)))
    (vlr-dwg-reactor "MarkRect"
      '((:vlr-beginSave    . mk:cb-beginsave)
        (:vlr-saveComplete . mk:cb-savedone)))
    (vlr-command-reactor "MarkRect"
      '((:vlr-commandEnded     . mk:cb-cmdend)
        (:vlr-commandCancelled . mk:cb-cmdend)
        (:vlr-commandFailed    . mk:cb-cmdend)))))

(mk:quiet-sync)
(princ (strcat "\nMarkRect загружен ("
               (if (mk:on-p) "включено" "выключено") ", "
               (if (mk:locked-p) "замок закрыт" "замок открыт")
               "). Справка: MKHELP"))
(princ)
