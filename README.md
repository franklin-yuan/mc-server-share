# MC Server Share

Did your friend who is hosting the MC Server go to bed? Never have to worry about your server going offline again! With MC Server Share, you can simply carry on hosting the server yourself, even if your friend turns their computer off. 

MC Server Share enables shared-hosting of MC servers on different computers.

Every shared world needs a GitHub repository, where the launcher saves the world, server settings and mods between sessions. One private repository can hold several worlds.

If you only want to play, skip to [connecting with friends](#5-connect-with-friends). Only people who want to host need the launcher and GitHub access.

## 1. Get the launcher

On 64-bit Windows, open [MC Server.bat](MC%20Server.bat), select **Download raw file** and save it in its own folder, such as `C:\MC`. Double-click the file.

## 2. Set up the group repository

If a friend has already shared a world, [download it here](#4-download-a-friends-world-to-host).

1. [Create a repository](https://github.com/new?owner=%40me&name=mc_servers&visibility=private) called `mc_servers`. Choose **Private**, leave the README, .gitignore and license options off, then select **Create repository**.
2. Copy the HTTPS URL from **Quick setup**. For an existing repository, use **Code → HTTPS**.
3. Open **Settings → Collaborators → Add people**. Invite friends who will host and send them the URL. They’ll be able to edit every world in the repository.

```text
https://github.com/YourGroup/mc_servers.git
```

### GitHub sign-in

The first time you share or download a world, Git may ask you to [sign in through your browser](https://docs.github.com/en/get-started/git-basics/caching-your-github-credentials-in-git). Use the account that owns the repository or accepted the invitation. Anyone hosting needs write access to save the group’s progress.

If Git picks the wrong account or denies access, check the repository URL and make sure you’ve accepted the invitation. To switch accounts for this session, choose **G — GitHub sign-in**, enter your GitHub username and finish signing in through the browser.

## 3. Create and share a world

1. Choose **N** and give the server a unique name.
2. Choose the Minecraft and Forge versions your mods require. The launcher sets up Java locally.

   ![Choosing Minecraft 1.20.1 and accepting the suggested Forge version](docs/versions.png)

3. Forge comes without mods. Choose **M** and copy your server mod `.jar` files into `Servers\CrazyCraft\mods`. Leave client-only mods out of this folder.
4. Check **Loaded Server**, then press Enter at the main menu to host.
5. Type `stop` in the console and press Enter to save the new world. Wait for `COMPLETE`.
6. After your server stops, Choose **S**. Approve Git and Git LFS setup if prompted. Paste the repository URL, check the branch name and approve the upload. If GitHub denies access, [check your sign-in](#github-sign-in) and try **S** again.

   ![Uploading CrazyCraft to its own branch in mc_servers](docs/share.png)

For another world, repeat these steps with a different server name. Press Enter when the launcher suggests your saved repository URL. Once uploaded, [connect with friends](#5-connect-with-friends).

## 4. Download a friend’s world to host

1. Accept the GitHub invitation to the repository containing the world. Choose **J**. Paste the repository URL and approve the server list. If access is denied, [check your sign-in](#github-sign-in) and try **J** again.
2. Enter the number beside the world you want. A busy world is already running or waiting for the previous host to finish uploading.

   ![Choosing CrazyCraft or Survival from the same repository](docs/pick.png)

3. Next time, use **W** to switch between servers already on your PC.

## 5. Connect with friends

For internet play without port forwarding, everyone joins the same private Tailscale network. Skip this setup if you’re all on the same home network. You can also use whatever alternate method you like to bypass port forwarding, tailscale is just built into the script.

1. One person chooses **T** and signs in to Tailscale. Approve installation if needed.
2. In [Tailscale Users](https://login.tailscale.com/admin/users), select **Invite users** and send an [invitation](https://tailscale.com/blog/invite-any-user) to each player.
3. Friends accept the invitation, [install Tailscale](https://tailscale.com/download/windows) and sign in with the account they used to accept. Make sure everyone is connected to the group’s tailnet.

## 6. Host and play

At the main menu, check **Loaded Server** and press Enter. While you host, other players can join your game, but the launcher prevents anyone else from starting a second copy of that world.

If you’re using Tailscale, send your friends the full address beside `Friends`, including the port. Everyone opens Minecraft Java Edition with the matching Forge version and required client mods, then selects **Multiplayer → Direct Connection**.

| Where you’re playing | Server address |
| --- | --- |
| On the hosting PC | The address beside `You`, usually `localhost:25565` |
| On Tailscale | The current host’s `Friends` address, including the port |
| On the same home network | The host’s local IPv4 address from `ipconfig` and port, e.g. `192.168.1.20:25565` |

## 7. Save and switch hosts

Type `stop` in the server console and press Enter. **Keep the tab open** while the server saves and uploads the world. Wait for `COMPLETE` and the dolphin before closing it. The next person can now host the latest save and send everyone their own address.

![Successful shutdown and the dolphin](docs/saved.png)

### If the upload fails after playing

The latest save stays on the last host’s PC. Until the upload finishes, nobody else can host that world.

1. On that same PC, make sure the server has stopped and the save is intact.
2. Check your internet connection. If GitHub denied access, use **G** to [sign in with the correct account](#github-sign-in).
3. Choose **R — Retry upload** and type `YES`. Wait for `COMPLETE` before another person takes over.
