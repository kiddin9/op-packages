'use strict';
'require view.adblock.common as Common';

return Common.createListView({
	file: '/etc/adblock/adblock.blocklist',
	placeholder: 'ads.example.com',
	applyAction: 'reload',
	descr: 'This is the local adblock blocklist to always-block certain domains.<br /> <em><b>Please note:</b></em> add only one domain per line. Comments introduced with \'#\' are allowed - ip addresses, wildcards and regex are not.',
	tooBigMsg: 'The blocklist is too big, unable to save modifications.',
	savedMsg: 'Blocklist modifications have been saved, reload adblock that changes take effect.',
	appliedMsg: 'Blocklist saved and adblock is reloading changes automatically.'
});
