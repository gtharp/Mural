import plistlib,sys
p=sys.argv[1]; d=plistlib.load(open(p,'rb'))
if 'spaces' in sys.argv[2:]: d['Spaces']={}
if 'displays' in sys.argv[2:]: d['Displays']={}
plistlib.dump(d,open(p,'wb'),fmt=plistlib.FMT_BINARY)
