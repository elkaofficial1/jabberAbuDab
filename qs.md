Setup an XMPP server component
slidgram uses the Jabber Component Protocol to connect to an XMPP server. slidgram itself needs to have a JID without a local part, such as telegram.example.org. In a typical deployment, slidgram runs on the same host as the XMPP server and connects to it via localhost. This requires adequate configuration of the XMPP server, and depends on the XMPP server software you are using.

This documentation explains how to do that for prosody and ejabberd. It might be outdated and you may want to check the official, up-to-date documentation of the XMPP server you are using. If you know how to set up slidge with other XMPP servers, please contribute to the docs. ;-)
Prosŏdy

Add a component block below the appropriate virtualhost in prosody.cfg.lua

Component "telegram.example.org"
  component_secret = "some-secret-string"


