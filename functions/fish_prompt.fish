function fish_prompt --description 'Minimal two-line, Pure-like prompt'
    set -l last_status $status

    printf '\n'
    set_color cyan
    printf '%s@%s ' "$USER" (prompt_hostname)
    set_color blue
    prompt_pwd --dir-length=0
    set_color normal

    if test $last_status -eq 0
        set_color magenta
    else
        set_color red
    end

    printf '❯ '
    set_color normal
end
