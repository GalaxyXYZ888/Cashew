# Web pages of Cashew Galaxy

The code of the app is on the branch [`main`](https://github.com/GalaxyXYZ888/Cashew). This branch only holds the pages at https://galaxyxyz888.github.io/Cashew/.

- `index.html` and `privacy.html`: the home page and privacy policy, needed for signing in with Google.
- `callback/`: after a bank login it passes the answer (`code` and `state`) to the app on the same phone. It stores nothing, has no server and loads nothing from elsewhere. The code only works once, and only together with a key that never leaves the phone.
