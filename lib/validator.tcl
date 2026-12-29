#!/usr/bin/wish
######################################################
#                ProjMan 2
#        Distributed under GNU Public License
# Author: Sergey Kalinin svk@nuk-svk.ru
# Copyright (c) "", 2022, https://nuk-svk.ru
######################################################
#
# JSON/YAML validity module
#
######################################################

package require json

proc TrimLeft {s} {
    regexp {^([ \t]*)(.*)$} $s -> indent rest
    return [list $indent $rest]
}

proc IsBlankOrComment {line} {
    set t [string trim $line]
    return [expr {$t eq "" || [string index $t 0] eq "#"}]
}

proc IsDocumentMarker {line} {
    set t [string trim $line]
    return [expr {$t eq "---" || $t eq "..."}]
}

proc CheckIndentChars {indent lineNo} {
    if {[string first "\t" $indent] >= 0} {
        return "line $lineNo: tab character in indentation (YAML forbids tabs)"
    }
    return ""
}

proc IsSeqLine {content} {
    if {![string match "-*" $content]} { return 0 }
    if {[string length $content] == 1} { return 1 }
    return [expr {[string index $content 1] eq " "}]
}

proc ParseKv {content} {
    if {[regexp {^((?:[^:#]|"[^"]*"|'[^']*')+?)\s*:\s*(.*)$} $content -> key val]} {
        return [list 1 $key $val]
    }
    return [list 0 "" ""]
}

proc ValidateYaml {txt} {
    set lines [split $txt "\n"]
    set lineNo 0
    set errors {}
    set stack {}
    set prevIndent 0
    set prevExpect 0

    foreach raw $lines {
        incr lineNo
        set line [string map {"\r" ""} $raw]
        if {[IsBlankOrComment $line]} { continue }
        if {[IsDocumentMarker $line]} {
            set stack {}; set prevExpect 0; continue
        }

        lassign [TrimLeft $line] indent content
        set err [CheckIndentChars $indent $lineNo]
        if {$err ne ""} { lappend errors $err; continue }

        set indentLen [string length $indent]
        set isSeq [IsSeqLine $content]
        lassign [ParseKv $content] isKv key val
        if {$isSeq} { set isKv 0 }

        # Проверка отступа
        if {[llength $stack] == 0} {
            if {$indentLen != 0} {
                lappend errors "line $lineNo: unexpected indentation (root level)"
                continue
            }
            lappend stack [list 0 0]
        } elseif {$indentLen > [lindex $stack end 0]} {
            if {!$prevExpect} {
                lappend errors "line $lineNo: unexpected indentation increase"
                continue
            }
            lappend stack [list $indentLen 0]
        } elseif {$indentLen < [lindex $stack end 0]} {
            while {[llength $stack] > 1 && [lindex $stack end 0] > $indentLen} {
                set stack [lreplace $stack end end]
            }
            if {[lindex $stack end 0] != $indentLen} {
                lappend errors "line $lineNo: inconsistent indentation (got $indentLen, expected [lindex $stack end 0])"
                continue
            }
        }

        set curExpect 0
        if {$isSeq} {
            set rest [string trimleft [string range $content 1 end]]
            if {$rest eq ""} {
                set curExpect 1
            } else {
                lassign [ParseKv $rest] rKv rKey rVal
                if {$rKv} {
                    set curExpect 1
                }
            }
        } elseif {$isKv} {
            if {$val eq ""} { set curExpect 1 }
        } else {
            lappend errors "line $lineNo: cannot parse line: $content"
            continue
        }

        set idx [expr {[llength $stack] - 1}]
        lset stack $idx 1 $curExpect
        set prevIndent $indentLen
        set prevExpect $curExpect
    }

    if {[llength $errors] == 0} { return [list 1 ""] }
    return [list 0 [join $errors "\n"]]
}

proc ValidateJson {txt} {
    if {[catch {json::json2dict $txt} result]} {
        return [list 0 $result]
    }
    return [list 1 ""]
}

proc ValidateFile {filename fileType} {
    if {![file exists $filename]} {
        return [list -1 "file not found: $filename"]
    }
    set fh [open $filename r]
    fconfigure $fh -encoding utf-8
    set txt [read $fh]
    close $fh
    return [ValidateText $txt $fileType]
}

proc ValidateText {txt textFormat} {
    switch -- [string tolower $textFormat] {
        json { return [ValidateJson $txt] }
        yaml - yml { return [ValidateYaml $txt] }
        default { return [list -1 "unknown format: $textFormat (expected json or yaml)"] }
    }
}

proc Validate {validityType} {
    set fileFullPath [FileOper::ReturnActiveFilePath]
    if {$fileFullPath eq ""} {return}
    set ext [string tolower [file extension $fileFullPath]]
    set fileType [string trim [string range $ext 1 end]]
    if {$fileType eq ""} {return}

    switch -- $validityType {
        file {
            set result [ValidateFile $fileFullPath $fileType]
            puts "Validate of the file $fileFullPath result:\n $result"
            ShowValidationErrors $result "file"
            return $result
        }
        text {
            set txt [[GetLatestTxtWidget] get 0.0 end]
            set result [ValidateText $txt $fileType]
            puts "Validate of the text result:\n$result"
            ShowValidationErrors $result "text"
            return $result
        }
        default {
            return
        }
    }
}

proc ShowValidationErrors {result what} {
    lassign $result status msg
    puts $what
    switch -- $what {
        text {set title "[::msgcat::mc "Text format validation"]"}
        file {set title "[::msgcat::mc "File format validation"]"}
    }

    if {$status == 1} {
        tk_messageBox -type ok -icon info -title $title \
            -message "$title: OK"
        return
    }
    if {$status != 0} {
        tk_messageBox -type ok -icon error -title $title \
            -message "$title: ERROR\n$msg"
        return
    }

    set errList {}
    foreach line [split $msg "\n"] {
        if {[regexp {^line (\d+):\s*(.*)$} $line -> ln txt]} {
            lappend errList [list $ln $txt]
        } elseif {[regexp {^end of file:\s*(.*)$} $line -> txt]} {
            lappend errList [list 0 $txt]
        } else {
            lappend errList [list 0 $line]
        }
    }

    set win .validationErrors
    catch {destroy $win}
    toplevel $win
    wm title $win $title

    set parent .
    set txtWidget [GetLatestTxtWidget]
    if {$txtWidget ne ""} {
        set parent [winfo toplevel $txtWidget]
    }

    wm transient $win $parent
    wm withdraw $win
    wm protocol $win WM_DELETE_WINDOW [list CloseValidationWindow $win]
    wm minsize $win 700 300

    ttk::label $win.hdr -text "[::msgcat::mc "Errors"]: [llength $errList]"
    pack $win.hdr -side top -fill x -padx 6 -pady 4

    ttk::treeview $win.tree -columns {line msg} -show headings -selectmode browse
    $win.tree heading line -text [::msgcat::mc "Line number"]  -anchor w
    $win.tree heading msg  -text [::msgcat::mc "Error message"] -anchor w
    $win.tree column line -width 70  -anchor w -stretch 0
    $win.tree column msg  -width 600 -anchor w -stretch 1

    foreach item $errList {
        lassign $item ln txt
        $win.tree insert {} end -values [list $ln $txt]
    }

    pack $win.tree -side top -fill both -expand 1 -padx 6 -pady 4

    ttk::button $win.close -text [::msgcat::mc "Close"] \
        -command [list CloseValidationWindow $win]
    pack $win.close -side bottom -pady 4

    bind $win.tree <ButtonRelease-1> [list OnTreeClick $win.tree %x %y]

    update idletasks

    FitTreeviewColumn $win.tree line [::msgcat::mc "Line number"] 24
    FitTreeviewColumn $win.tree msg  [::msgcat::mc "Error message"] 24

    set w 700
    set h 300
    CenterWindowOnParent $win $parent $w $h

    wm deiconify $win
    update
    CenterWindowOnParent $win $parent $w $h
}

proc CenterWindowOnParent {win parent w h} {
    update idletasks
    set px [winfo rootx $parent]
    set py [winfo rooty $parent]
    set pw [winfo width  $parent]
    set ph [winfo height $parent]

    set x [expr {$px + ($pw - $w) / 2}]
    set y [expr {$py + ($ph - $h) / 2}]

    set screenW [winfo screenwidth  $win]
    set screenH [winfo screenheight $win]
    if {$x < 0} { set x 0 }
    if {$y < 0} { set y 0 }
    if {$x + $w > $screenW} { set x [expr {$screenW - $w}] }
    if {$y + $h > $screenH} { set y [expr {$screenH - $h}] }

    wm geometry $win "${w}x${h}+${x}+${y}"
}

proc FitTreeviewColumn {tree column headingText {pad 20}} {
    set font [ttk::style lookup Treeview -font]
    if {$font eq ""} {
        set font TkDefaultFont
    }

    set maxPx [font measure $font $headingText]

    set colIdx [lsearch -exact [$tree cget -columns] $column]
    foreach item [$tree children {}] {
        set vals [$tree item $item -values]
        set txt [lindex $vals $colIdx]
        set txt [string map {"\t" "    " "\n" " "} $txt]
        set px [font measure $font $txt]
        if {$px > $maxPx} { set maxPx $px }
    }

    $tree column $column -width [expr {$maxPx + $pad}]
}

proc OnTreeClick {tree x y} {
    global cfgVariables
    set region [$tree identify region $x $y]
    if {$region ne "cell" && $region ne "tree"} { return }
    set row [$tree identify row $x $y]
    if {$row eq ""} { return }
    $tree selection set $row

    set vals [$tree item $row -values]
    set lineNumber [lindex $vals 0]
    if {$lineNumber eq "" || $lineNumber == 0} { return }

    set txtWidget [GetLatestTxtWidget]
    if {$txtWidget eq ""} { return }

    set ::currentValidationWidget $txtWidget

    $txtWidget mark set insert "$lineNumber.0"
    $txtWidget see "$lineNumber.0"
    focus $txtWidget

    catch {$txtWidget tag remove validationError 1.0 end}
    $txtWidget tag add validationError "$lineNumber.0" "$lineNumber.0 lineend"
    $txtWidget tag configure validationError -background $cfgVariables(selectLightBg)
}

proc CloseValidationWindow {win} {
    if {[info exists ::currentValidationWidget]} {
        set txtWidget $::currentValidationWidget
        if {$txtWidget ne ""} {
            catch {$txtWidget tag remove validationError 1.0 end}
        }
        unset -nocomplain ::currentValidationWidget
    }
    catch {destroy $win}
}

proc CenterWindow {win w h} {
    update idletasks
    set screenW [winfo screenwidth $win]
    set screenH [winfo screenheight $win]
    set x [expr {($screenW - $w) / 2}]
    set y [expr {($screenH - $h) / 2}]
    if {$x < 0} { set x 0 }
    if {$y < 0} { set y 0 }
    wm geometry $win "${w}x${h}+${x}+${y}"
}

# if {$argc != 2} {
    # puts stderr "usage: $argv0 <file> <json|yaml>"
    # exit 2
# }
# 
# set filename [lindex $argv 0]
# set fileType     [lindex $argv 1]
# 
# if {[catch {ValidateFile $filename $fileType} res]} {
    # puts stderr "ERROR: $res"
    # exit 2
# }
# 
# lassign $res status msg
# 
# switch -- $status {
    # 1 { puts "OK"; exit 0 }
    # 0 { puts stderr "INVALID:\n$msg"; exit 1 }
    # default { puts stderr "ERROR: $msg"; exit 2 }
# }
