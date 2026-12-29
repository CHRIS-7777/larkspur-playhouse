#!/bin/sh
cd /srv/playhouse
perl -Ilib -MPlayhouse::Store=create -e 'create()'
perl till daemon -m production -l http://127.0.0.1:7070 &
exec perl playhouse prefork -m production -w 4 -c 40 -l 'http://*:8080'
