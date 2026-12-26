# add an agent

one file, for example `scripts/box/agents/myagent.sh`:

```bash
# shellcheck shell=bash
agent_installed()  { command -v myagent >/dev/null; }
agent_install()    { curl -fsSL https://example.com/install.sh | sh; }
agent_signed_in()  { myagent status; }     # exit 0 if signed in
agent_login()      { myagent login; }      # runs in the person's terminal
agent_run()        { myagent serve; }      # stays running. oldtop restarts it when it ends
agent_pair()       { agent_phone_help; }
agent_phone_help() { echo "how to reach it from a phone"; }
```

- all of it runs as the user `agent`, in `/home/agent/work`, without sudo
- names are lowercase letters and numbers, starting with a letter
- before the install: put the name into `AGENTS` in `out/oldtop.conf`
- on a running box: copy the file to `/opt/oldtop/scripts/box/agents/`, then `sudo oldtop add-agent myagent`
- use the maker's own installer and link its docs in a comment
