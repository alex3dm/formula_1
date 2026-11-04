from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from tests.support import require_module


class BackgroundPreparationTests(unittest.TestCase):
    def snapshot(self,tags=None):
        positions=[(39.9679,43.40995),(39.9681,43.40995),(39.9681,43.41005),(39.9679,43.41005)]
        nodes=[dict(type='node',id=i+1,lon=lon,lat=lat,timestamp='2021-01-01T00:00:00Z',visible=True)
               for i,(lon,lat) in enumerate(positions)]
        way=dict(type='way',id=42,nodes=[1,2,3,4,1],timestamp='2021-02-01T00:00:00Z',visible=True,
                 tags={'building':'hotel',**(tags or {})})
        return dict(historical_epoch='2021-09-26T00:00:00Z',elements=[*nodes,way])

    def prepare(self,data):
        function=getattr(require_module('tools.prepare_background'),'prepare_background',None)
        self.assertTrue(callable(function),'historical background preparation is missing')
        return function(data,(39.968,43.410,0))

    def test_historical_nodes_produce_metric_footprint_with_honest_level_height(self):
        items=self.prepare({'snapshots':[self.snapshot({'building:levels':'3'})]})
        self.assertEqual(len(items),1)
        item=items[0]
        self.assertEqual(item['id'],'background-osm-42')
        self.assertEqual(item['kind'],'background')
        self.assertEqual(item['confidence'],'estimated')
        self.assertAlmostEqual(item['height_m'],11.6)
        self.assertIn('estimated',item['evidence'].lower())
        points=item['footprint_enu']
        self.assertEqual(len(points),4)
        self.assertTrue(15<max(p[0] for p in points)-min(p[0] for p in points)<17)
        self.assertTrue(10<max(p[1] for p in points)-min(p[1] for p in points)<12)
        self.assertIn('osm-background-2021',item['source_ids'])

    def test_height_tag_is_retained_instead_of_fitting_the_skyline(self):
        item=self.prepare({'snapshots':[self.snapshot({'height':'27.5','building:levels':'6'})]})[0]
        self.assertEqual(item['height_m'],27.5)
        self.assertIn('historical OSM height',item['evidence'])

    def test_future_nodes_open_or_duplicate_ways_are_rejected(self):
        good=self.snapshot()
        future=deepcopy(good);future['elements'][0]['timestamp']='2022-01-01T00:00:00Z'
        wrong_epoch=deepcopy(good);wrong_epoch['historical_epoch']='2026-01-01T00:00:00Z'
        open_way=deepcopy(good);open_way['elements'][-1]['nodes']=[1,2,3,4]
        for bundle in ({'snapshots':[future]},{'snapshots':[wrong_epoch]},{'snapshots':[open_way]},
                       {'snapshots':[good,good]}):
            with self.subTest(bundle=bundle),self.assertRaises(ValueError):
                self.prepare(bundle)

    def test_cli_retains_raw_provenance_and_refuses_existing_output(self):
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            source=Path(directory)/'source.json'
            output=Path(directory)/'bundle.json'
            source.write_text(json.dumps({'snapshots':[self.snapshot()]}))
            command=[sys.executable,'-m','tools.prepare_background','--input',str(source),'--output',str(output)]
            result=subprocess.run(command,cwd=root,capture_output=True,text=True,timeout=10)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertTrue(output.is_file(),'validated raw background bundle was not written')
            data=json.loads(output.read_text())
            self.assertEqual(data['historical_epoch'],'2021-09-26')
            self.assertEqual(data['snapshots'][0]['elements'][-1]['id'],42)
            self.assertIn('opendatacommons.org',data['license'])
            output.write_text('foreign user work')
            result=subprocess.run(command,cwd=root,capture_output=True,text=True,timeout=10)
            self.assertNotEqual(result.returncode,0,'must not silently overwrite a pre-existing source bundle')
            self.assertEqual(output.read_text(),'foreign user work')
