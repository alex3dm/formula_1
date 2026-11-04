import unittest
from tests.support import require_module


class LandmarkPreparationTests(unittest.TestCase):
    def test_relation_members_join_without_losing_or_inventing_vertices(self):
        module=require_module('tools.prepare_landmarks')
        a,b,c,d=(0,0),(2,0),(2,3),(0,3)
        self.assertEqual(module.assemble_ring([[a,b],[d,c],[d,a],[b,c]]),[a,b,c,d,a])

    def test_unconnected_and_multiple_outer_rings_are_rejected(self):
        module=require_module('tools.prepare_landmarks')
        for rings in ([[(0,0),(1,0)],[(5,5),(6,6)]],
                      [[(0,0),(1,0),(1,1),(0,0)],[(5,5),(6,5),(6,6),(5,5)]]):
            with self.subTest(rings),self.assertRaises(ValueError):
                module.assemble_ring(rings)
