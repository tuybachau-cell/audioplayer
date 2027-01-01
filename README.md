# BulkLoop

An iPhone audio player with bulk import, playlists, background play, A/B loop, and separate speed and pitch. Needs iOS 16 or later.

## 1. Build it on GitHub

1. Sign in at github.com and create a new repository. Private is fine.
2. On your PC, unzip this project and open the `BulkLoop` folder.
3. In the new repository, choose **uploading an existing file**. Drag in everything **inside** the `BulkLoop` folder, including `.github`, then click **Commit changes**.
4. Open the **Actions** tab. A build called "Build iPhone app" starts by itself and takes several minutes.
5. When it has a green tick, open it and download **BulkLoop** under Artifacts. Unzip that to get `BulkLoop.ipa`.

If no build starts, the `.github` folder was probably not uploaded. Choose **Add file > Create new file**, name it `.github/workflows/build.yml`, and paste in the text of that file from this project.

If the build has a red cross, open it, expand **Show errors**, and copy the lines there.

## 2. Install it from Windows

1. Install Sideloadly from its official site, sideloadly.io. Follow its instructions for the Apple components it needs.
2. Connect the iPhone by USB and tap **Trust** on the phone.
3. Drag `BulkLoop.ipa` into Sideloadly, enter your Apple ID, and press **Start**.
4. On the iPhone, turn on **Settings > Privacy & Security > Developer Mode** and restart when asked.
5. Go to **Settings > General > VPN & Device Management**, tap your Apple ID, and tap **Trust**.

With a free Apple ID the app stops opening after 7 days. Install the same `.ipa` again with the same Apple ID, without deleting the app first, and your playlists stay.

## 3. Import your soundtracks

1. Tap **+** to make a playlist and open it.
2. Tap the import button at the top right.
3. Choose **Import files** and select as many as you like, or **Import whole folder** to take every audio file in a folder, including its subfolders.

The app keeps its own copies, so the originals stay where they are and the copies use extra space. Files that are already imported are not copied twice. Apple Music subscription tracks can't be imported because they are protected.
