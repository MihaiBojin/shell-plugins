# Display the actual user, short hostname and directory above a status chevron.
# Native prompt expansion renders the identity without starting a process.
setopt PROMPT_PERCENT
PROMPT_EOL_MARK=''

PROMPT=$'\n%F{cyan}%n@%m%f %F{blue}%~%f\n%(?.%F{magenta}❯.%F{red}❯)%f '
RPROMPT=''
