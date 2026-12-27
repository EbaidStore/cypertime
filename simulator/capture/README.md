# Flow capture

Records the full flow as one side-by-side clip: the app at phone width on the left, the simulator's
monitor panel on the right, both live screens in one screenshot.

    # 1. server + simulator running, console paired (see ../README or root README)
    # 2. adjust paths in wrapper.html if the repo is not at /downloads/cybercafe
    node record_flow.mjs                 # writes ./vid4/000.jpg ... (820x844, one per ~0.8s)
    ffmpeg -y -framerate 0.81 -i vid4/%03d.jpg -c:v libx264 -pix_fmt yuv420p \
           -vf "scale=820:844:flags=lanczos" -movflags +faststart demo.mp4

Needs puppeteer-core and a Chrome at /usr/bin/google-chrome. The wrapper loads the app in one iframe and
simulator/monitor.html in the other so the whole frame is a single real capture.
